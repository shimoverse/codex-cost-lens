import Foundation

// The optional local recorder pins one verified user and workspace. Do not
// offer its report to a different account or when the last check is stale.
struct ResetHistory {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Cost Lens/Reset History")
    let scope: String
    let last: Observation?
    let report: Report?

    // Dates in the companion's daily log and CSV are always Pacific.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    struct Possibility: Decodable {
        enum Source: String, Decodable { case previous, personal, weekly }
        let source: Source
        let start, end: Double
    }

    struct BalanceDay {
        let date: Date
        var reading: Date?
        var left: Double?
        var refill = false
    }

    struct Report: Decodable {
        struct Point: Decodable {
            let at, left: Double
            let segment: Int
            let refill: Bool?
        }
        let scope, state, updated, prediction, reason, start: String
        let permission, alertMode: String
        let at, now, trendStart: Double
        let due: Double?
        let outlook: [Possibility]?
        let trend: [Point]
        let early, fits, refills: Int
        let events, older: [[String?]]
        let daily, past, credits, deltas, alerts: [[String]]
        let savedActivity: [[String]]?

        func balanceDays(at now: Date, live: WeeklyUsage?) -> [BalanceDay] {
            let calendar = ResetHistory.calendar
            let today = calendar.startOfDay(for: now)
            var days = (-9...0).map { BalanceDay(date: calendar.date(byAdding: .day, value: $0, to: today)!) }
            func include(_ date: Date, _ left: Double, _ refill: Bool) {
                guard date <= now, let i = days.lastIndex(where: { $0.date <= date }) else { return }
                if refill { days[i].refill = true }
                if date >= (days[i].reading ?? .distantPast) {
                    days[i].reading = date
                    days[i].left = left
                }
            }
            for point in trend {
                include(Date(timeIntervalSince1970: point.at), point.left, point.refill == true)
            }
            if let live, live.valid(at: now), (0...100).contains(live.remaining) {
                include(live.recorded, live.remaining, false)
            }
            // Old companions already mark confirmed refills in the daily log.
            if outlook == nil {
                let format = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
                for i in days.indices where days[i].left != nil {
                    let key = days[i].date.formatted(format)
                    days[i].refill = daily.contains { row in
                        row.count == 7 && row[0] == key && row[4].components(separatedBy: " · ").contains {
                            Observation.Kind(rawValue: $0) != nil
                        }
                    }
                }
            }
            return days
        }

        static func load(from directory: URL, scope: String) -> Report? {
            let url = directory.appendingPathComponent("reset-history.json")
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size <= 8 * 1024 * 1024,
                  let data = try? Data(contentsOf: url),
                  let report = try? JSONDecoder().decode(Self.self, from: data),
                  report.scope == scope, report.trendStart > 0, report.now > report.trendStart,
                  report.now < 253402300800, report.trend.allSatisfy({
                      (report.trendStart...report.now).contains($0.at) && (0...100).contains($0.left)
                  }) else { return nil }
            return report
        }
    }

    func nextPossible(at now: Date, scheduled: Date?) -> Possibility? {
        // A new live deadline can arrive before the companion's next poll.
        // Suppress the old cycle until both readings agree.
        guard let report, let due = report.due, let scheduled, scheduled > now,
              abs(scheduled.timeIntervalSince1970 - due) < 600,
              let last, last.after <= report.at else { return nil }
        let deadline = scheduled.timeIntervalSince1970
        let previous = Possibility(source: .previous, start: last.due, end: last.due)
        let candidates = report.outlook ?? [previous]
        return candidates.first { item in
            guard item.start <= item.end, item.end - item.start <= 86400,
                  item.start <= deadline, item.end > now.timeIntervalSince1970 else { return false }
            if item.source == .previous {
                return last.kind == .early && report.events.first?.first == "Early" &&
                    item.start == last.due && item.end == last.due && last.due <= deadline - 600
            }
            return item.start > last.before
        }
    }

    // A scheduled deadline alone cannot establish when a reset happened.
    // The journal supplies the two readings bracketing an observed refill.
    struct Observation: Decodable {
        enum Kind: String, Decodable {
            case early = "Early", scheduled = "Fits schedule", unclear = "Timing unclear"
        }
        let scope: String
        let before, after, from, to, due: Double
        let kind: Kind
        let redeemed: Bool?

        func valid(at now: Date) -> Bool {
            guard before > 0, before < after, after <= now.timeIntervalSince1970,
                  after - before < 7 * 86400, due > before, due - before <= 8 * 86400,
                  from >= 0, to <= 100, to - from >= 5, to >= 90 || to - from >= 20 else { return false }
            switch kind {
            case .early: return after < due - 600
            case .scheduled: return after >= due
            case .unclear: return after >= due - 600
            }
        }

        private var start: Date { Date(timeIntervalSince1970: before) }
        private var end: Date { Date(timeIntervalSince1970: after) }
        private var sameDay: Bool { Calendar.billing.isDate(start, inSameDayAs: end) }

        private func day(_ date: Date) -> String {
            Calendar.billing.isDate(date, equalTo: Date(), toGranularity: .year)
                ? stamp(date) : date.formatted(date: .abbreviated, time: .omitted)
        }

        var change: String {
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
            return from.formatted(format) + "% → " + to.formatted(format) + "%"
        }

        var dates: String { sameDay ? day(start) : day(start) + " – " + day(end) }
        var summary: String { dates + " · " + change }

        private var timing: String {
            guard kind == .early else { return kind.rawValue }
            // The reset occurred no later than the first higher reading.
            let minutes = Int((due - after) / 60)
            let lead = minutes >= 1440 ? "\(minutes / 1440)d \(minutes % 1440 / 60)h"
                : minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
            return "At least " + lead + " early"
        }

        var window: String {
            let shift = TimeZone.current.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: end)
            func clock(_ date: Date, ending: Bool) -> String {
                var style = Date.FormatStyle.dateTime.hour().minute()
                if shift { style = style.timeZone(.specificName(.short)) }
                else if ending { style = style.timeZone(.genericName(.short)) }
                return (sameDay ? "" : day(date) + ", ") + date.formatted(style)
            }
            return "Between " + clock(start, ending: false) + " and " + clock(end, ending: true)
        }

        var help: String {
            let heading = "Last observed reset" + (sameDay ? " · " + day(start) : "")
            return heading + "\n" + window + "\n" + change + " · " + timing +
                (redeemed == true ? "\nSaved reset used" : "")
        }

        var accessibility: String { help.replacingOccurrences(of: " → ", with: " to ") }
    }

    init?(for account: AccountStatus?, now: Date, in directory: URL = folder) {
        guard let account, account.fresh(now), let id = account.syncID, id.count == 64,
              let saved = try? String(contentsOf: directory.appendingPathComponent("account"), encoding: .utf8),
              saved == id else { return nil }
        scope = id
        report = Report.load(from: directory, scope: id)
        let url = directory.appendingPathComponent("last-reset.json")
        if let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
           info.isRegularFile == true, let size = info.fileSize, size <= 4096,
           let data = try? Data(contentsOf: url),
           let observed = try? JSONDecoder().decode(Observation.self, from: data),
           observed.scope == id, observed.valid(at: now) {
            last = observed
        } else {
            last = nil
        }
    }

}

// The menu bar and the open panel must agree, even if scanning lags the live check.
struct QuotaDisplay {
    let percentage: String?
    let title: String
    let accessibility: String

    static func number(remaining value: Double) -> String {
        if value > 0 && value < 100 - 99.9 { return "<0.1" }
        if value < 100 && value > 99.9 { return ">99.9" }
        return value.formatted(.number.precision(.fractionLength(0...1)))
    }

    init(online: Bool, checking: Bool, report: AccountStatus?, now: Date) {
        guard online, let report, report.fresh(now), let weekly = report.weekly,
              weekly.valid(at: now), (0...100).contains(weekly.used) else {
            percentage = nil
            title = online && checking ? "…" : "—"
            let status = !online ? "online check off" : checking ? "checking" : "unavailable"
            accessibility = "ChatGPT Cost Lens, weekly Codex allowance on your ChatGPT plan, " + status
            return
        }
        let number = Self.number(remaining: weekly.remaining)
        title = number + "%"
        percentage = title
        accessibility = "ChatGPT Cost Lens, " + number + " percent of weekly Codex allowance remaining on your ChatGPT plan"
    }
}
