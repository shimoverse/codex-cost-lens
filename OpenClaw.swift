import Foundation
import Combine

// A daily estimate, never a synthetic Codex request. This is the entire
// OpenClaw payload a Mac can opt into sharing.
struct OpenClawDay: Codable, Equatable {
    let date: Date
    let tokens: Int
    let cost: Double

    var valid: Bool {
        (1...1_000_000_000_000).contains(tokens) && cost.isFinite && cost > 0 && cost <= 1_000_000_000
    }

    static func label(_ day: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func grouped(_ rows: [Self], in period: Period) -> [Self] {
        let matching = rows.filter { $0.valid && $0.date >= period.from && $0.date < period.to }
        return Dictionary(grouping: matching) { period.calendar.startOfDay(for: $0.date) }
            .map { day, values in
                Self(date: day, tokens: values.reduce(0) { $0 + $1.tokens }, cost: values.reduce(0) { $0 + $1.cost })
            }.sorted { $0.date > $1.date }
    }
}

// Decode only the fields needed from a single calendar day's sessions.usage.
// Ignore the configured default model, costs, labels, paths and routing details.
private struct OpenClawReport: Decodable {
    struct Cache: Decodable { let status: String }
    struct Session: Decodable {
        struct Usage: Decodable {
            struct Group: Decodable {
                struct Totals: Decodable {
                    let input, output, cacheRead, cacheWrite, totalTokens: Int?
                }
                let provider, model: String?
                let totals: Totals?
            }
            let modelUsage: [Group]?
            let totalTokens: Int?
        }
        let agentId, sessionId, channel: String?
        let includedSessionIds: [String]?
        let usage: Usage?
    }
    let updatedAt: Double?
    let startDate, endDate: String
    let sessions: [Session]
    let cacheStatus: Cache?
}

// Only the date, count and estimate are retained. An empty day is still a
// successful check, distinct from a missing, truncated or warming report.
struct OpenClawHistory: Codable {
    enum Failure: Error { case incomplete, warming }
    private struct Check: Codable {
        let date: Date
        let usage: OpenClawDay?
        let sampled: Date
    }
    private var checks: [Check] = []
    private(set) var checked: Date?
    private(set) var zone: String = ""
    var days: [OpenClawDay] { checks.compactMap(\.usage) }
    var checkedDays: Int { checks.count }

    // Replace the current day every five minutes. Fill one additional day
    // per background scan until the last 30 days have been checked.
    func next(at now: Date, calendar: Calendar, force: Bool, skipping: Set<Date> = []) -> Date? {
        let today = calendar.startOfDay(for: now)
        guard !force, zone == calendar.timeZone.identifier, let checked,
              calendar.isDate(checked, inSameDayAs: now),
              (0..<300).contains(now.timeIntervalSince(checked)) else { return today }
        for i in 1..<30 {
            let day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -i, to: today)!)
            if !skipping.contains(day), !checks.contains(where: { $0.date == day &&
                !calendar.isDate($0.sampled, inSameDayAs: day) }) { return day }
        }
        return nil
    }

    mutating func apply(_ data: Data, day: Date, calendar: Calendar, now: Date) throws {
        let label = OpenClawDay.label(day, calendar: calendar)
        let report = try JSONDecoder().decode(OpenClawReport.self, from: data)
        guard report.startDate == label, report.endDate == label,
              report.sessions.count < OpenClawGateway.sessionLimit else { throw Failure.incomplete }
        // The gateway can serve the last "fresh" result while rebuilding its
        // 30-second cache. Never stamp an old response as a successful poll.
        if let stamp = report.updatedAt, abs(now.timeIntervalSince1970 - stamp / 1000) > 45 {
            throw Failure.warming
        }
        if let status = report.cacheStatus?.status, status != "fresh" { throw Failure.warming }

        struct Identity: Hashable { let agent, session: String }
        var seen = Set<Identity>()
        var tokens = 0, cost = 0.0
        for session in report.sessions where session.channel == "telegram" {
            guard let agent = session.agentId, !agent.isEmpty, let id = session.sessionId, !id.isEmpty
            else { throw Failure.incomplete }
            guard let usage = session.usage else { throw Failure.warming }
            for instance in Set((session.includedSessionIds ?? []) + [id]) {
                guard !instance.isEmpty, seen.insert(Identity(agent: agent, session: instance)).inserted
                else { throw Failure.incomplete }
            }
            guard let groups = usage.modelUsage, !groups.isEmpty else {
                if usage.totalTokens == 0 { continue }
                throw Failure.incomplete
            }
            for group in groups {
                guard group.provider == "openai" || group.provider == "openai-codex",
                      let model = group.model, let (input, cached, output) = prices[model] else { continue }
                guard let t = group.totals, let i = t.input, let r = t.cacheRead, let w = t.cacheWrite,
                      let o = t.output, let n = t.totalTokens,
                      [i,r,w,o,n].allSatisfy({ (0...1_000_000_000_000).contains($0) }),
                      i + r + w + o == n, tokens <= 1_000_000_000_000 - n else { throw Failure.incomplete }
                // OpenClaw input excludes cache reads/writes. Totals can cover
                // many calls, so a per-request long-context threshold is unsafe.
                tokens += n
                cost += (Double(i)*input + Double(r)*cached + Double(w)*input*1.25 + Double(o)*output) / 1e6
            }
        }
        let usage = OpenClawDay(date: day, tokens: tokens, cost: cost)
        guard tokens == 0 || usage.valid else { throw Failure.incomplete }
        let today = calendar.startOfDay(for: now)
        let floor = calendar.date(byAdding: .day, value: -29, to: today)!
        guard day >= calendar.startOfDay(for: floor), day <= today, day == calendar.startOfDay(for: day)
        else { throw Failure.incomplete }
        if zone != calendar.timeZone.identifier { self = Self(); zone = calendar.timeZone.identifier }
        // Yesterday needs a final pass for activity after the last poll.
        checks.removeAll { $0.date == day || $0.date < calendar.startOfDay(for: floor) || $0.date > today }
        checks.append(Check(date: day, usage: tokens == 0 ? nil : usage, sampled: now))
        if day == today { checked = now }
    }
}

// Keep the potentially slow CLI off the Codex scan queue. None of its output,
// including stderr, is persisted. Turning tracking off invalidates in-flight reads.
@MainActor final class OpenClawTracker: ObservableObject {
    typealias Fetch = (String, TimeZone, URL?) throws -> Data
    private let delays: [TimeInterval]
    @Published private(set) var executable: URL?
    private let defaults: UserDefaults
    private let fetch: Fetch
    private let key = "openClawTelegram.v1"
    private let queue = DispatchQueue(label: "local.costlens.openclaw", qos: .utility)
    private var request = 0
    private var retryAfter = Date.distantPast
    private var missed = Set<Date>()
    @Published private(set) var history = OpenClawHistory()
    @Published private(set) var enabled = false
    @Published private(set) var reading = false
    @Published private(set) var notice: String?
    var changed: (() -> Void)?

    init(load: Bool, defaults: UserDefaults = .standard, delays: [TimeInterval] = [4, 10, 20],
         fetch: @escaping Fetch = OpenClawGateway.fetch) {
        self.delays = delays
        self.defaults = defaults
        self.fetch = fetch
        if load, let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(OpenClawHistory.self, from: data) {
            executable = defaults.url(forKey: key + ".cli")
            history = saved
            enabled = true
        }
    }

    func setEnabled(_ value: Bool, calendar: Calendar) {
        guard enabled != value else { return }
        request += 1
        enabled = value
        reading = false
        history = OpenClawHistory()
        missed.removeAll()
        notice = nil
        retryAfter = .distantPast
        if value {
            defaults.set(try? JSONEncoder().encode(history), forKey: key)
            refresh(calendar: calendar, force: true)
        } else {
            executable = nil
            defaults.removeObject(forKey: key + ".cli")
            defaults.removeObject(forKey: key)
        }
        changed?()
    }

    func select(_ url: URL?, calendar: Calendar) {
        guard enabled, url.map(OpenClawGateway.isExecutable) ?? true else { return }
        request += 1
        reading = false
        executable = url
        defaults.set(url, forKey: key + ".cli")
        notice = nil
        refresh(calendar: calendar, force: true)
    }

    func refresh(calendar: Calendar, force: Bool) {
        let now = Date()
        guard enabled, !reading, force || now >= retryAfter else { return }
        if !history.zone.isEmpty && history.zone != calendar.timeZone.identifier {
            history = OpenClawHistory()
            missed.removeAll()
            defaults.set(try? JSONEncoder().encode(history), forKey: key)
            changed?()
        }
        guard let day = history.next(at: now, calendar: calendar, force: force, skipping: missed) else { return }
        reading = true
        read(day, calendar: calendar, now: now, attempt: 0)
    }

    private func read(_ day: Date, calendar: Calendar, now: Date, attempt: Int) {
        let generation = request
        let label = OpenClawDay.label(day, calendar: calendar)
        queue.async { [fetch, executable, history] in
            let result = Result { () -> OpenClawHistory in
                var next = history
                let data = try fetch(label, calendar.timeZone, executable)
                try next.apply(data, day: day, calendar: calendar, now: Date())
                return next
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == generation else { return }
                self.reading = false
                let today = calendar.isDate(day, inSameDayAs: now)
                do {
                    self.history = try result.get()
                    self.defaults.set(try JSONEncoder().encode(self.history), forKey: self.key)
                    if today { self.missed.removeAll() }
                    self.notice = self.missed.isEmpty ? nil : "Some past days are still unavailable. Retrying automatically."
                    self.retryAfter = .distantPast
                    self.changed?()
                } catch OpenClawHistory.Failure.warming where attempt < self.delays.count {
                    self.reading = true
                    self.notice = "OpenClaw is refreshing usage. Checking again shortly…"
                    DispatchQueue.main.asyncAfter(deadline: .now() + self.delays[attempt]) { [weak self] in
                        guard let self, self.request == generation else { return }
                        self.read(day, calendar: calendar, now: now, attempt: attempt + 1)
                    }
                } catch {
                    if !today { self.missed.insert(day) }
                    self.retryAfter = now.addingTimeInterval(today ? 300 : 0)
                    switch error {
                    case OpenClawGateway.Failure.missingCLI:
                        self.notice = "OpenClaw wasn’t found. Enable tracking on the Mac running the gateway."
                    case OpenClawGateway.Failure.unsupportedMode:
                        self.notice = "Check that the OpenClaw command works and the gateway is in local mode."
                    case OpenClawGateway.Failure.unavailable:
                        self.notice = "Can’t reach the local OpenClaw gateway. Check that it’s running and allows usage reports."
                    default:
                        self.notice = "OpenClaw’s report is incomplete. Keeping the last successful readings and retrying automatically."
                    }
                }
            }
        }
    }
}

// A headless helper can launch the same app under the signed-in Mac user.
// A sharing request applies only to the code pairing present at launch.
struct OpenClawLaunch {
    let track: Bool
    private var pairing: UUID?

    init(arguments: [String] = [], paired: UUID? = nil) {
        track = arguments.contains("--track-openclaw")
        if track && arguments.contains("--share-openclaw") { pairing = paired }
    }

    mutating func consumeSharing(active: UUID?, enabled: Bool) -> Bool {
        defer { pairing = nil }
        return enabled && pairing != nil && pairing == active
    }
}
