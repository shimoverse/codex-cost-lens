import Foundation

// Account buckets have date labels, not timestamps. Retain those labels even
// when the billing time zone differs from the time zone of this Mac.
struct AccountActivity {
    struct Comparison {
        let reported: Int64
        let days: Int
        let latest: Date
        let recorded: Int64
        let recordedCost: Double
        let incomplete: Bool

        // A scenario using the observed mix of input, cache, output and models.
        // It never enters the ledger, plan comparison or sync payload.
        var difference: Int64 { reported - recorded }
        var matchedFraction: Double { reported == 0 ? 0 : Double(recorded) / Double(reported) }
        var scenario: Double? {
            // Never project more tokens than we actually priced.
            guard !incomplete, difference > 0, difference <= recorded, recordedCost > 0 else { return nil }
            return Double(difference) * (recordedCost / Double(recorded))
        }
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

    // Compare aggregate counts over the same reported dates. Never sum positive
    // daily differences: a cutoff shift could move activity to an adjacent day.
    func compare(_ snapshot: Snapshot, period: Period, activeScope: String, paired: Bool) -> Comparison? {
        guard activeScope == scope else { return nil }
        let calendar = period.calendar
        var labels = Set<Date>()
        var reported: Int64 = 0
        var day = period.from
        while day < period.to && day <= snapshot.date {
            if let tokens = totals[Self.key(day, in: calendar)] {
                let (sum, overflow) = reported.addingReportingOverflow(tokens)
                guard !overflow else { return nil }
                reported = sum
                labels.insert(day)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        guard let latest = labels.max() else { return nil }
        var recorded: Int64 = 0
        var cost = 0.0
        var incomplete = snapshot.issues > 0
        for event in snapshot.events where event.date >= period.from && event.date < period.to && event.date <= snapshot.date {
            guard labels.contains(calendar.startOfDay(for: event.date)) else { continue }
            // Linked snapshots already passed the account filter and deduplication.
            // Standalone scans may contain other users and unverified providers.
            guard paired || event.owner == scope, let price = event.counts.estimate(event.model) else {
                incomplete = true
                continue
            }
            for count in [event.counts.input_tokens, event.counts.output_tokens] {
                let (sum, overflow) = recorded.addingReportingOverflow(Int64(count))
                guard count >= 0, !overflow else { return nil }
                recorded = sum
            }
            cost += price
        }
        return Comparison(reported: reported, days: labels.count, latest: latest, recorded: recorded,
                          recordedCost: cost, incomplete: incomplete)
    }
}
