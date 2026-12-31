import Foundation

// Presentation only. Never save these amounts as usage or send them to other Macs.
struct HistoryEstimate {
    let tokensByDay: [Date: Int64]
    var tokens: Int64 { tokensByDay.values.reduce(0, +) }
    var days: Int { tokensByDay.count }
    let ratePerMillion: Double
    let sampleRequests: Int
    func cost(for tokens: Int64) -> Double { Double(tokens) / 1_000_000 * ratePerMillion }
    var cost: Double { cost(for: tokens) }

    // Account dates have no specified time zone. Match identical dates first.
    // A surplus may cover the previous/next date. Across a run of matched dates
    // each intermediate request can move one day, replaced by its neighbor.
    // Never reuse a match, jump a gap or create a deficit on a covered day.
    static func unmatched(reported: [Int64], recorded: [Int64]) -> [Int64] {
        precondition(reported.count == recorded.count)
        var matched = zip(reported, recorded).map { min($0, $1) }
        var missing = zip(reported, matched).map(-)
        var extra = zip(recorded, matched).map(-)
        var source = 0, target = 0
        while source < extra.count && target < missing.count {
            if extra[source] == 0 { source += 1; continue }
            if missing[target] == 0 { target += 1; continue }
            let between = (min(source, target) + 1)..<max(source, target)
            let credit = min(extra[source], missing[target], matched[between].min() ?? Int64.max)
            if credit == 0 {
                // Nothing else on the far side of this gap is reachable.
                if source < target { source += 1 } else { target += 1 }
                continue
            }
            extra[source] -= credit
            missing[target] -= credit
            for i in between { matched[i] -= credit }
        }
        return missing
    }
}

extension Snapshot {
    // Run once on the same deduplicated snapshot used for recorded pricing.
    // Each date contributes the same amount regardless of the selected tab.
    func estimatedWindows(_ renewalDay: Int, calendar cal: Calendar, activity: AccountActivity?,
                          scope: String?, now: Date, verifiedSync: Bool = false, includeArchive: Bool = false) -> [Period] {
        var periods = windows(renewalDay, calendar: cal, throughToday: true, includeArchive: includeArchive)
        guard let scope, !scope.isEmpty, let activity, activity.scope == scope,
              activity.checked <= now, date <= now else { return periods }
        let today = cal.startOfDay(for: date)
        func start(_ offset: Int) -> Date {
            cal.startOfDay(for: cal.date(byAdding: .day, value: offset, to: today)!)
        }
        let history = Period(from: start(-134), to: today, calendar: cal)
        guard let report = activity.summary(period: history, through: date, activeScope: scope),
              report.total > 0 else { return periods }
        let dates = (-135...0).map(start)
        let index = Dictionary(dates.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: max)
        var reported = Array(repeating: Int64(0), count: dates.count)
        var recorded = reported
        for day in report.days {
            if let i = index[day.date] { reported[i] = day.tokens }
        }
        let trainingStart = start(-30)
        var sampleTokens: Int64 = 0
        var sampleCost = 0.0, requests = 0
        var sampleDays = Set<Int>()
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let utcToday = utc.date(from: cal.dateComponents([.year, .month, .day], from: today))!
        // Scans tend to group requests by date. Reuse the last interval
        // without assuming that records from different Macs are sorted.
        var days = DayBuckets(cal)
        var i = 0
        for event in events where event.date <= date && event.date >= dates[0] {
            // Sync has already verified ownership before stripping the identifier.
            guard event.hermes || event.owner == scope || (verifiedSync && event.owner == nil) else { continue }
            // Do not let live usage dilute yesterday's estimate. The sole
            // exception is a timestamp still belonging to yesterday in UTC.
            if event.date >= today && event.date >= utcToday { continue }
            if event.date < dates[i] || (i + 1 < dates.count && event.date >= dates[i + 1]) {
                guard let day = index[days.startOfDay(for: event.date)] else { continue }
                i = day
            }
            let c = event.counts
            let (count, overflow) = c.input_tokens.addingReportingOverflow(c.output_tokens)
            guard !overflow, c.input_tokens >= 0, c.output_tokens >= 0,
                  recorded[i] <= Int64.max - Int64(count) else { return periods }
            recorded[i] += Int64(count)
            // Subtract Hermes conservatively, but its sign-in cannot be verified.
            guard !event.hermes, event.date >= trainingStart, reported[i] > 0, count > 0,
                  let bill = c.bill(event.model, speed: event.speed) else { continue }
            guard sampleTokens <= Int64.max - Int64(count) else { return periods }
            sampleTokens += Int64(count)
            sampleCost += bill.total
            requests += 1
            sampleDays.insert(i)
        }
        guard requests >= 100, sampleDays.count >= 3, sampleTokens >= 1_000_000 else { return periods }
        let rate = sampleCost * 1_000_000 / Double(sampleTokens)
        guard rate.isFinite, rate > 0 else { return periods }
        let missing = HistoryEstimate.unmatched(reported: reported, recorded: recorded)
        for i in periods.indices {
            let period = periods[i]
            var tokensByDay = [Date: Int64]()
            for j in missing.indices where missing[j] > 0 && dates[j] >= period.from && dates[j] < period.to {
                // summary() has already checked the sum of the entire report.
                tokensByDay[dates[j]] = missing[j]
            }
            if !tokensByDay.isEmpty {
                periods[i].history = HistoryEstimate(tokensByDay: tokensByDay, ratePerMillion: rate,
                                                     sampleRequests: requests)
            }
        }
        return periods
    }
}
