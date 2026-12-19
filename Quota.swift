import Foundation

// The optional local recorder pins one verified user and workspace. Do not
// offer its report to a different account or when the last check is stale.
struct ResetHistory {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Cost Lens/Reset History")
    let scope: String
    let last: Observation?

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

        private var change: String {
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
            return from.formatted(format) + "% → " + to.formatted(format) + "%"
        }

        var summary: String {
            let dates = sameDay ? day(start) : day(start) + " – " + day(end)
            return dates + " · " + change
        }

        private var timing: String {
            guard kind == .early else { return kind.rawValue }
            // The reset occurred no later than the first higher reading.
            let minutes = Int((due - after) / 60)
            let lead = minutes >= 1440 ? "\(minutes / 1440)d \(minutes % 1440 / 60)h"
                : minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
            return "At least " + lead + " early"
        }

        var help: String {
            let heading = "Last observed reset" + (sameDay ? " · " + day(start) : "")
            let shift = TimeZone.current.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: end)
            func clock(_ date: Date, ending: Bool) -> String {
                var style = Date.FormatStyle.dateTime.hour().minute()
                if shift { style = style.timeZone(.specificName(.short)) }
                else if ending { style = style.timeZone(.genericName(.short)) }
                return (sameDay ? "" : day(date) + ", ") + date.formatted(style)
            }
            let window = "Between " + clock(start, ending: false) + " and " + clock(end, ending: true)
            return heading + "\n" + window + "\n" + change + " · " + timing +
                (redeemed == true ? "\nSaved reset used" : "")
        }

        var accessibility: String { help.replacingOccurrences(of: " → ", with: " to ") }
    }

    init?(for account: AccountStatus?, now: Date, in directory: URL = folder) {
        guard Self.report(for: account, now: now, in: directory) != nil, let id = account?.syncID else { return nil }
        scope = id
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

    static func report(for account: AccountStatus?, now: Date, in directory: URL = folder) -> URL? {
        guard let account, account.fresh(now), let id = account.syncID, id.count == 64,
              let saved = try? String(contentsOf: directory.appendingPathComponent("account"), encoding: .utf8),
              saved == id else { return nil }
        let page = directory.appendingPathComponent("Weekly Resets.html")
        guard (try? page.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return page
    }
}

// The menu bar and the open panel must agree, even if scanning lags the live check.
struct QuotaDisplay {
    let percentage: String?
    let title: String
    let accessibility: String

    init(online: Bool, checking: Bool, report: AccountStatus?, now: Date) {
        guard online, let report, report.fresh(now), let weekly = report.weekly,
              weekly.valid(at: now), (0...100).contains(weekly.used) else {
            percentage = nil
            title = online && checking ? "…" : "—"
            let status = !online ? "online check off" : checking ? "checking" : "unavailable"
            accessibility = "ChatGPT Cost Lens, weekly Codex allowance on your ChatGPT plan, " + status
            return
        }
        let value = weekly.remaining
        let number: String
        if weekly.used < 100 && weekly.used > 99.9 { number = "<0.1" }
        else if weekly.used > 0 && weekly.used < 0.1 { number = ">99.9" }
        else { number = value.formatted(.number.precision(.fractionLength(0...1))) }
        title = number + "%"
        percentage = title
        accessibility = "ChatGPT Cost Lens, " + number + " percent of weekly Codex allowance remaining on your ChatGPT plan"
    }
}
