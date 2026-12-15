import Foundation

// Account buckets have date labels, not timestamps. Retain those labels even
// when the billing time zone differs from the time zone of this Mac.
struct AccountActivity: Codable {
    struct Day: Identifiable {
        let date: Date
        let tokens: Int64
        var id: Date { date }
    }
    struct Summary {
        let total: Int64
        let days: [Day]
    }

    private struct Reply: Decodable {
        struct Bucket: Decodable { let startDate: String, tokens: Int64 }
        let dailyUsageBuckets: [Bucket]?
    }

    let scope: String
    private let totals: [Int: Int64]
    let checked: Date
    fileprivate var dayCount: Int { totals.count }

    private static func key(_ date: Date, in calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return parts.year! * 10000 + parts.month! * 100 + parts.day!
    }

    init(_ data: Data, scope: String, checked: Date = Date()) throws {
        guard !scope.isEmpty, let rows = try JSONDecoder().decode(Reply.self, from: data).dailyUsageBuckets,
              !rows.isEmpty else { throw ReadFailure.noData }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let format = Date.ISO8601FormatStyle().year().month().day()
        var result = [Int: Int64]()
        for row in rows {
            guard row.startDate.utf8.count == 10, row.tokens >= 0,
                  let date = try? format.parse(row.startDate), format.format(date) == row.startDate else {
                throw ReadFailure.unexpectedReply
            }
            let key = Self.key(date, in: utc)
            if let existing = result[key], existing != row.tokens { throw ReadFailure.unexpectedReply }
            result[key] = row.tokens
        }
        totals = result
        self.scope = scope
        self.checked = checked
    }

    // A moving daily report may correct a past date. Replace the whole day,
    // never sum successive downloads. Preserve only the visible history window.
    private init(scope: String, totals: [Int: Int64], checked: Date) {
        self.scope = scope
        self.totals = totals
        self.checked = checked
    }

    fileprivate func retaining(_ previous: Self?, through now: Date, calendar: Calendar) -> Self? {
        guard checked <= now, !scope.isEmpty,
              let first = calendar.date(byAdding: .day, value: -134, to: now) else { return nil }
        let dates = Self.key(first, in: calendar)...Self.key(now, in: calendar)
        var retained = [Int: Int64]()
        if let previous, previous.scope == scope, previous.checked <= checked {
            retained = previous.totals.filter { dates.contains($0.key) && $0.value >= 0 }
        }
        let incoming = totals.filter { dates.contains($0.key) && $0.value >= 0 }
        guard !incoming.isEmpty else { return nil }
        retained.merge(incoming) { _, replacement in replacement }
        return Self(scope: scope, totals: retained, checked: checked)
    }

    // Only the history estimate uses these totals. They never become recorded requests.
    func summary(period: Period, through now: Date, activeScope: String) -> Summary? {
        guard activeScope == scope else { return nil }
        let calendar = period.calendar
        var rows = [Day]()
        var total: Int64 = 0
        var day = period.from
        while day < period.to && day <= now {
            if let tokens = totals[Self.key(day, in: calendar)] {
                let (sum, overflow) = total.addingReportingOverflow(tokens)
                guard !overflow else { return nil }
                total = sum
                rows.append(Day(date: day, tokens: tokens))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = calendar.startOfDay(for: next)
        }
        guard !rows.isEmpty else { return nil }
        return Summary(total: total, days: rows.reversed())
    }
}

// One account and workspace at a time. No messages, thread identifiers, prices
// or credentials. Only access after the signed-in identity has been verified.
struct ActivityHistory {
    let defaults: UserDefaults
    private let key = "accountDaily.v1"
    init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    func clear() { defaults.removeObject(forKey: key) }

    func read(scope: String, now: Date = Date(), calendar: Calendar = .billing) -> AccountActivity? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard data.count <= 32_768,
              let stored = try? PropertyListDecoder().decode(AccountActivity.self, from: data),
              stored.scope == scope,
              let valid = stored.retaining(nil, through: now, calendar: calendar) else {
            clear()
            return nil
        }
        if valid.dayCount != stored.dayCount, let data = try? PropertyListEncoder().encode(valid) {
            defaults.set(data, forKey: key)
        }
        return valid
    }

    func update(_ report: AccountActivity, scope: String, now: Date = Date(),
                calendar: Calendar = .billing) -> AccountActivity? {
        guard !scope.isEmpty, scope == report.scope else { return nil }
        let old = read(scope: scope, now: now, calendar: calendar)
        if let old, old.checked > report.checked { return old }
        guard let next = report.retaining(old, through: now, calendar: calendar) else { return old }
        if let data = try? PropertyListEncoder().encode(next) { defaults.set(data, forKey: key) }
        return next
    }
}
