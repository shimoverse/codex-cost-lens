import Foundation

// All offsets count backwards from a fixed local noon. Account rows are
// calendar labels, even in the fixture that crosses a daylight-saving change.
private struct HistoryFixture {
    let calendar: Calendar
    let now: Date
    let scope = "example"

    init(month: Int = 6, day: Int = 15, zone: String = "UTC") {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: zone)!
        calendar = cal
        now = cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    func date(_ ago: Int) -> Date {
        calendar.date(byAdding: .day, value: -ago, to: now)!
    }

    func report(_ rows: [Int: Int64]) throws -> AccountActivity {
        let buckets: [[String: Any]] = rows.map { ago, tokens in
            let parts = calendar.dateComponents([.year, .month, .day], from: date(ago))
            let label = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            return ["startDate": label, "tokens": tokens]
        }
        let data = try JSONSerialization.data(withJSONObject: ["dailyUsageBuckets": buckets])
        return try AccountActivity(data, scope: scope, checked: now)
    }

    // Uncached input to this model costs exactly $1 per million.
    func calls(_ ago: Int, count: Int, input: Int = 10_000) -> [Event] {
        let usage = Counts(input_tokens: input, cached_input_tokens: 0, cache_write_input_tokens: 0,
                           output_tokens: 0, total_tokens: input)
        return (0..<count).map { index in
            Event(date: date(ago).addingTimeInterval(-Double(index)), model: "gpt-6.1-terra",
                  counts: usage, cumulative: (index + 1) * input,
                  identity: digest("synthetic-\(ago)-\(index)"), owner: scope)
        }
    }

    var sample: [Event] { [2, 3, 4].flatMap { calls($0, count: 40) } }
    var sampleRows: [Int: Int64] { [2: 400_000, 3: 400_000, 4: 400_000] }

    func estimate(_ rows: [Int: Int64], extra: [Event] = [], renewal: Int = 1) throws -> [Period] {
        let data = try report(sampleRows.merging(rows) { _, new in new })
        return Snapshot(events: sample + extra, date: now)
            .estimatedWindows(renewal, calendar: calendar, activity: data,
                              scope: scope, now: now, verifiedSync: false)
    }
}

private func expectHistory(_ period: Period, _ tokens: Int64, days: Int = 1,
                           rate: Double = 1, file: StaticString = #file, line: UInt = #line) {
    let cost = Double(tokens) * rate / 1_000_000
    let points = period.dailyCosts
    precondition(points.count == period.dayCount && points.first?.date == period.from &&
                 points.last?.date == period.lastDay, "Chart dates", file: file, line: line)
    precondition(points.reduce(0) { $0 + $1.requests } == period.requests, "Chart requests", file: file, line: line)
    precondition(points.reduce(0) { $0 + $1.estimatedTokens } == tokens, "History tokens", file: file, line: line)
    precondition(abs(points.reduce(0) { $0 + $1.total } - period.estimateTotal) < 1e-8,
                 "Chart total", file: file, line: line)
    let chart = DailyChart(period, showing: .models)
    for point in points {
        precondition(abs(point.models.values.reduce(0, +) - point.recordedCost) < 1e-8,
                     "Only attribute priced requests to models", file: file, line: line)
        precondition(abs((chart.segments(for: point).last?.end ?? 0) - point.total) < 1e-8,
                     "Model stacks must match daily totals", file: file, line: line)
    }
    precondition(abs(period.estimateTotal - period.total - cost) < 1e-8, "Estimate", file: file, line: line)
    precondition(period.hasEstimate == (tokens > 0 || period.available), "Availability", file: file, line: line)
    if tokens == 0 {
        precondition(period.history == nil, "Unexpected supplement", file: file, line: line)
        return
    }
    guard let estimate = period.history else { preconditionFailure("No supplement", file: file, line: line) }
    precondition(estimate.tokens == tokens && estimate.days == days, "Dates or tokens", file: file, line: line)
    precondition(abs(estimate.ratePerMillion - rate) < 1e-8, "Rate", file: file, line: line)
    precondition(abs(estimate.cost - cost) < 1e-8, "Cost", file: file, line: line)
}

private func testHistoryCalibration(_ f: HistoryFixture) throws {
    // Exactly 100 requests, 1M tokens, three distinct completed dates. The
    // oldest eligible date is outside the rolling window (which includes today).
    let rows: [Int: Int64] = [2: 400_000, 3: 300_000, 30: 300_000, 10: 500_000]
    let events = f.calls(2, count: 40) + f.calls(3, count: 30) + f.calls(30, count: 30)
    func estimate(_ sample: [Event], _ data: [Int: Int64]) throws -> Period {
        Snapshot(events: sample, date: f.now).estimatedWindows(1, calendar: f.calendar,
            activity: try f.report(data), scope: f.scope, now: f.now, verifiedSync: false)[0]
    }
    let boundary = try estimate(events, rows)
    expectHistory(boundary, 500_000)
    precondition(boundary.history?.sampleRequests == 100)
    // Fail each threshold independently. The other two remain satisfied.
    let fewer = f.calls(2, count: 39, input: 11_000) + Array(events.dropFirst(40))
    expectHistory(try estimate(fewer, rows), 0)
    let smaller = f.calls(2, count: 1, input: 9_999) + Array(events.dropFirst())
    expectHistory(try estimate(smaller, rows), 0)
    expectHistory(try estimate(f.calls(2, count: 50) + f.calls(3, count: 50), rows), 0)
    for age in [0, 31] {
        let replacement = Array(events.prefix(70)) + f.calls(age, count: 30)
        expectHistory(try estimate(replacement, [2: 400_000, 3: 300_000, age: 300_000, 10: 500_000]), 0)
    }
    expectHistory(try estimate(events, [2: 400_000, 3: 300_000, 10: 500_000]), 0)
    expectHistory(try estimate(events, [2: 400_000, 3: 300_000, 30: 0, 10: 500_000]), 0)
    let unsupported = events.map {
        Event(date: $0.date, model: "unknown", counts: $0.counts, cumulative: $0.cumulative, owner: f.scope)
    }
    expectHistory(try estimate(unsupported, rows), 0)

    // 80 calls cost $0.80. Forty Fast calls cost $3.976 (3K uncached,
    // 12K reads, 1K writes, 4K output per call). Total $4.776 / 1.6M.
    // Cache and reasoning are subsets of input and output respectively.
    let counts = Counts(input_tokens: 16_000, cached_input_tokens: 12_000,
                        cache_write_input_tokens: 1_000, output_tokens: 4_000, total_tokens: 20_000)
    let fast = (0..<40).map { index in
        Event(date: f.date(4).addingTimeInterval(-Double(index)), model: "gpt-6.2-sol", counts: counts,
              cumulative: (index + 1) * 20_000, owner: f.scope, reasoningTokens: 3_000, speed: .fast)
    }
    let mixed = try estimate(Array(f.sample.prefix(80)) + fast,
                             [2: 400_000, 3: 400_000, 4: 800_000, 10: 1_000_000])
    expectHistory(mixed, 1_000_000, rate: 2.985)
    precondition(abs(mixed.total - 4.776) < 1e-8 && mixed.confirmedFast == 40)
    let fastDay = mixed.dailyCosts.first { $0.date == f.calendar.startOfDay(for: f.date(4)) }!
    precondition(abs(fastDay.total - 3.976) < 1e-8 && fastDay.tokens == 800_000 && !fastDay.hasEstimate)
}

private func testHistoryIsolation(_ f: HistoryFixture) throws {
    let report = try f.report(f.sampleRows.merging([10: 200_000]) { _, new in new })
    func estimate(_ events: [Event], _ activity: AccountActivity?, scope: String? = "example",
                  verified: Bool = false) -> Period {
        Snapshot(events: events, date: f.now).estimatedWindows(1, calendar: f.calendar,
            activity: activity, scope: scope, now: f.now, verifiedSync: verified)[0]
    }
    expectHistory(estimate(f.sample, nil), 0)
    expectHistory(estimate(f.sample, report, scope: nil), 0)
    expectHistory(estimate(f.sample, report, scope: "different"), 0)
    expectHistory(estimate([], report), 0)
    var anonymous = f.sample, foreign = f.sample, hermes = f.sample
    for i in anonymous.indices {
        anonymous[i].owner = nil
        foreign[i].owner = "different"
        hermes[i].owner = nil
        hermes[i].hermes = true
    }
    expectHistory(estimate(anonymous, report), 0)
    expectHistory(estimate(foreign, report), 0)
    expectHistory(estimate(foreign, report, verified: true), 0)
    expectHistory(estimate(hermes, report), 0)
    // Hermes can already account for tokens but cannot set the rate.
    var agent = f.calls(10, count: 6)
    for i in agent.indices { agent[i].owner = nil; agent[i].hermes = true }
    let supplemented = estimate(f.sample + agent, report)
    expectHistory(supplemented, 140_000)
    precondition(supplemented.history?.sampleRequests == 120)

    // The verified sync path strips owners and deduplicates shared requests.
    let snapshot = Snapshot(events: f.sample + f.calls(10, count: 10), date: f.now)
    let batches = try [UUID(), UUID()].map {
        try SyncBatch(snapshot, device: $0, scope: f.scope, includeHermes: false)
    }
    let combined = try SyncBatch.combined(batches, now: f.now, weekly: nil)
    let merged = estimate(combined.events, report, verified: true)
    expectHistory(merged, 100_000)
    precondition(merged.requests == 130 && merged.history?.sampleRequests == 130)
    expectHistory(estimate(combined.events, report), 0)
    expectHistory(estimate(combined.events, report, scope: "different", verified: true), 0)
}

private func testHistoryAllocation() {
    // Independent oracle: process demands oldest first, always using the
    // earliest supply before it expires. Different allocations may be equally
    // good, but the total residual must match and covered dates stay covered.
    let chain = HistoryEstimate.unmatched(reported: [0, 1, 1, 0, 1], recorded: [1, 1, 0, 1, 0])
    precondition(chain.allSatisfy { $0 == 0 })
    var cases: [[Int64]] = [[]]
    for _ in 0..<4 { cases = cases.flatMap { row in [0, 1, 2].map { row + [$0] } } }
    for reported in cases {
        for recorded in cases {
            var supply = recorded
            var expected: Int64 = 0
            for day in reported.indices {
                var needed = reported[day]
                for neighbor in (day - 1)...(day + 1) where supply.indices.contains(neighbor) {
                    let used = min(needed, supply[neighbor])
                    supply[neighbor] -= used
                    needed -= used
                }
                expected += needed
            }
            let actual = HistoryEstimate.unmatched(reported: reported, recorded: recorded)
            precondition(actual.reduce(0, +) == expected)
            for day in reported.indices {
                precondition((0...max(0, reported[day] - recorded[day])).contains(actual[day]))
            }
        }
    }
}

private func testHistoryReconciliation(_ f: HistoryFixture) throws {
    // Repeated scans do not accumulate estimates. New records replace the
    // estimated portion, and an account correction can reduce it to zero.
    for count in [0, 1, 1, 7, 10, 12] {
        let periods = try f.estimate([10: 100_000], extra: f.calls(10, count: count))
        let p = periods[0]
        expectHistory(p, Int64(max(0, 10 - count) * 10_000))
        precondition(p.requests == 120 + count && p.bills.values.reduce(0) { $0 + $1.requests } == p.requests)
        precondition(abs(p.estimateTotal - max(1.30, p.total)) < 1e-8)
    }
    expectHistory(try f.estimate([10: 0], extra: f.calls(10, count: 5))[0], 0)
    expectHistory(try f.estimate([10: 5_000_000_000])[0], 5_000_000_000)
    expectHistory(try f.estimate([10: Int64.max, 11: 1])[0], 0)
    expectHistory(try f.estimate([0: 400_000, -1: 400_000])[0], 0)

    // An excess must not be spent twice or travel across a missing date.
    let surplus = f.calls(10, count: 10)
    expectHistory(try f.estimate([11: 100_000, 10: 0, 9: 100_000], extra: surplus)[0], 100_000)
    expectHistory(try f.estimate([12: 100_000, 10: 0], extra: surplus)[0], 100_000)
    let chain = f.calls(12, count: 10) + surplus
    let shifted: [Int: Int64] = [12: 0, 11: 100_000, 10: 0, 9: 100_000]
    expectHistory(try f.estimate(shifted, extra: chain)[0], 0)
    expectHistory(try f.estimate(shifted, extra: Array(chain.reversed()))[0], 0)
    // Use same-day tokens before consuming a neighbor's residual.
    expectHistory(try f.estimate([11: 100_000, 10: 60_000], extra: surplus)[0], 60_000)
    // Do not use today's as-yet-unreported work to erase yesterday.
    let current = try f.estimate([1: 100_000, 0: 0], extra: f.calls(0, count: 10))
    expectHistory(current[0], 100_000)
    expectHistory(current[5], 0)
    // At noon in UTC+14 the reported UTC date can still be yesterday.
    let east = HistoryFixture(zone: "Pacific/Kiritimati")
    let crossing = try east.estimate([1: 100_000], extra: east.calls(0, count: 10))
    expectHistory(crossing[0], 0)
    expectHistory(crossing[5], 0)
    precondition(crossing[5].requests == 10)
}

private func testHistoryPeriods(_ f: HistoryFixture) throws {
    // June 1 is the cycle boundary. Both selections have identical raw
    // requests, yet the rolling estimate includes additional May activity.
    let periods = try f.estimate([10: 100_000, 17: 300_000, 19: 100_000])
    let cycle = periods[0], past = periods[1], rolling = periods[4]
    expectHistory(cycle, 100_000)
    expectHistory(past, 400_000, days: 2)
    expectHistory(rolling, 500_000, days: 3)
    precondition(cycle.requests == rolling.requests && cycle.total == rolling.total)
    precondition(past.requests == 0 && !past.available && past.hasEstimate && past.total == 0)
    for period in [cycle, past, rolling] {
        precondition(period.estimateDescription.contains("from account history."))
        precondition(period.estimateDescription.hasSuffix("Best-effort estimate for informational purposes only."))
    }
    precondition(past.bills.isEmpty && past.efforts.isEmpty && past.models.isEmpty && past.active.isEmpty)
    precondition(past.standardTotal == 0 && past.fastTotal == 0 && past.confirmedFast == 0)
    precondition(abs(rolling.estimateTotal - cycle.estimateTotal - past.estimateTotal) < 1e-8)
    precondition(rollingDetail(rolling, comparedTo: cycle)?.contains("≈$0.40") == true)
    // Reconcile across the renewal boundary once, before slicing into periods.
    let shifted = try f.estimate([15: 100_000, 14: 0], extra: f.calls(14, count: 10))
    for i in [0, 1, 4] { expectHistory(shifted[i], 0) }
    let equal = try f.estimate([17: 700_000], renewal: 17)
    precondition(equal[0].from == equal[4].from && equal[0].estimateTotal == equal[4].estimateTotal)
    let longer = try HistoryFixture(month: 5, day: 31).estimate([30: 700_000])
    expectHistory(longer[0], 700_000)
    expectHistory(longer[4], 0)
    precondition(rollingDetail(longer[4], comparedTo: longer[0])?.contains("≈$0.70") == true)
    let dst = HistoryFixture(month: 3, day: 12, zone: "America/Los_Angeles")
    let spring = try dst.estimate([5: 100_000, 4: 450_000], renewal: 8)
    expectHistory(spring[0], 50_000)
    expectHistory(spring[1], 100_000)
    expectHistory(spring[4], 150_000, days: 2)
}

private func testDailyCharts(_ f: HistoryFixture) {
    var source = Snapshot(date: f.now)
    for model in prices.keys.sorted() {
        let normal = f.calls(1, count: 1)[0], long = f.calls(1, count: 1, input: 300_000)[0]
        source.events.append(Event(date: normal.date, model: model, counts: normal.counts,
                                   cumulative: normal.cumulative))
        source.events.append(Event(date: long.date, model: model, counts: long.counts,
                                   cumulative: long.cumulative, speed: .fast))
    }
    source.messages = [MessageEvent(date: f.date(1), kind: .prompt),
                       MessageEvent(date: f.now, kind: .reply), MessageEvent(date: f.now, kind: .prompt)]
    var period = source.windows(1, calendar: f.calendar)[4]
    let today = f.calendar.startOfDay(for: f.now)
    let yesterday = f.calendar.startOfDay(for: f.date(1))
    period.history = HistoryEstimate(tokensByDay: [yesterday: 200_000, today: 100_000],
                                     ratePerMillion: 1, sampleRequests: 120)
    let models = DailyChart(period, showing: .models)
    let messages = DailyChart(period, showing: .messages)
    let cost = DailyChart(period, showing: .cost)
    precondition(models.metrics == [.cost, .models, .messages])
    precondition(models.legend == period.modelsByCost.prefix(2).map(DailySeries.model) + [.other])
    let busy = models.days[28], partial = models.days[29]
    precondition(busy.models == period.models && busy.models.count == prices.count)
    precondition(abs(models.segments(for: busy).last!.end - busy.total) < 1e-8)
    precondition(cost.segments(for: busy).count == 1 && cost.segments(for: busy)[0].amount == busy.total)
    precondition(models.segments(for: partial).map(\.id) == [.other])
    precondition(messages.segments(for: busy).map(\.id) == [.prompts])
    let pair = messages.segments(for: partial)
    precondition(pair.map(\.id) == [.prompts, .replies] && pair.last?.start == 1 && pair.last?.end == 2)
    precondition(messages.segments(for: messages.days[0]).isEmpty && messages.latest == 29)
    source.events.removeAll()
    let localOnly = DailyChart(source.windows(1, calendar: f.calendar)[4], showing: .cost)
    precondition(localOnly.metrics == [.messages] && localOnly.metric == .messages)
    source.messages.removeAll()
    precondition(DailyChart(source.windows(1, calendar: f.calendar)[4], showing: .messages).metrics.isEmpty)
    print("PASS • daily cost, model grouping, unassigned costs and local message charts")
}

private func testDailyCosts() throws {
    // Both DST transitions and a day that starts at 01:00. The sample is
    // recorded two to four days ago. History adds a partial and a full day.
    let fixtures = [HistoryFixture(month: 3, day: 12, zone: "America/Los_Angeles"),
                    HistoryFixture(month: 11, day: 5, zone: "America/Los_Angeles"),
                    HistoryFixture(month: 9, day: 10, zone: "America/Santiago")]
    for f in fixtures {
        let periods = try f.estimate([4: 450_000, 7: 100_000, 0: 900_000], extra: f.calls(0, count: 1))
        let points = periods[MenuPeriod.rolling.rawValue].dailyCosts
        precondition(points.map(\.date) == (0..<30).reversed().map { f.calendar.startOfDay(for: f.date($0)) })
        let partial = points[25], history = points[22], empty = points[28], today = points[29]
        precondition(partial.requests == 40 && partial.recordedTokens == 400_000 && partial.estimatedTokens == 50_000)
        precondition(abs(partial.recordedCost - 0.4) < 1e-8 && abs(partial.estimatedCost - 0.05) < 1e-8)
        precondition(history.hasEstimate && history.requests == 0 && history.tokens == 100_000)
        precondition(empty.tokens == 0 && empty.total == 0 && !empty.hasEstimate)
        precondition(today.tokens == 10_000 && !today.hasEstimate && periods[5].dailyCosts.count == 1)
        precondition(points.reduce(0) { $0 + $1.tokens } == 1_360_000)
    }
    print("PASS • daily costs, priced tokens, history allocation, empty days and billing time zones")
}

func testHistoryEstimate() throws {
    let fixture = HistoryFixture()
    try testHistoryCalibration(fixture)
    try testHistoryIsolation(fixture)
    testHistoryAllocation()
    try testHistoryReconciliation(fixture)
    try testHistoryPeriods(fixture)
    testDailyCharts(fixture)
    try testDailyCosts()
    print("PASS • historical calibration, account isolation, reconciliation, replay and billing boundaries")
}
