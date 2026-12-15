import Foundation

// Account buckets have date labels, not timestamps. Retain those labels even
// when the billing time zone differs from the time zone of this Mac.
struct AccountActivity {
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

    private static func key(_ date: Date, in calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return parts.year! * 10000 + parts.month! * 100 + parts.day!
    }

    init(_ data: Data, scope: String) throws {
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
    }

    // Account totals are an independent readout. They never enter the cost ledger.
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
            day = next
        }
        guard !rows.isEmpty else { return nil }
        return Summary(total: total, days: rows.reversed())
    }
}
