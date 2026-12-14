import Foundation

func testActivity() throws {
    let scope = syncScope("person", "workspace")!
    var calendar = Calendar.billing
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }
    let now = date(12)
    func report(_ rows: String) throws -> AccountActivity {
        try AccountActivity(Data("{\"dailyUsageBuckets\":\(rows)}".utf8), scope: scope)
    }
    let data = try report("""
        [{"startDate":"2026-03-10","tokens":50000},
         {"startDate":"2026-03-10","tokens":50000},
         {"startDate":"2026-03-08","tokens":150000},
         {"startDate":"2026-03-13","tokens":2000000},
         {"startDate":"2026-03-07","tokens":5000000}]
        """)
    func event(_ day: Int) -> Event {
        let counts = Counts(input_tokens: 40_000, cached_input_tokens: 10_000,
                            cache_write_input_tokens: 0, output_tokens: 10_000, total_tokens: 50_000)
        return Event(date: date(day, hour: 23), model: "gpt-6.2-sol", counts: counts,
                     cumulative: day * 50_000, identity: digest("sample-\(day)"), owner: scope)
    }
    var snapshot = Snapshot(events: [event(7),event(8),event(9),event(10),event(11)], date: now)
    let cycle = snapshot.windows(8, calendar: calendar)[0]
    func compare(_ snapshot: Snapshot) -> AccountActivity.Comparison? {
        data.compare(snapshot, period: cycle, activeScope: scope, paired: false)
    }
    // Missing days are unknown. Use 8 and 10 only, including the local evening
    // across a DST change. The 7th, 9th, 11th and future dates cannot affect it.
    let valid = compare(snapshot)!
    assert(valid.reported == 200_000 && valid.recorded == 100_000 && valid.days == 2)
    assert(valid.latest == calendar.startOfDay(for: date(10)))
    assert(abs(valid.scenario! - 0.322) < 0.000001)
    let thin = try report(#"[{"startDate":"2026-03-08","tokens":100001}]"#)
    assert(thin.compare(snapshot, period: cycle, activeScope: scope, paired: false)?.scenario == nil)
    var partial = snapshot
    partial.issues = 1
    assert(compare(partial)?.scenario == nil)
    assert(cycle.total == snapshot.windows(8,calendar:calendar)[0].total && cycle.requests == 4)
    assert(data.compare(snapshot, period: cycle, activeScope: "other", paired: true) == nil)
    let today = snapshot.windows(8, calendar: calendar)[5]
    assert(data.compare(snapshot, period: today, activeScope: scope, paired: false) == nil)
    let zero = try report(#"[{"startDate":"2026-03-08","tokens":0}]"#)
    let low = zero.compare(snapshot, period: cycle, activeScope: scope, paired: false)!
    assert(low.reported == 0 && low.difference == -50_000 && low.scenario == nil)
    assert(compare(Snapshot(date: now))?.scenario == nil)
    // A verified paired snapshot no longer carries the original account identifiers.
    let peer = try SyncBatch(snapshot, device: UUID(), scope: scope, includeHermes: false)
    let merged = try SyncBatch.combined([peer, peer], now: now, weekly: nil)
    let paired = data.compare(merged, period: cycle, activeScope: scope, paired: true)!
    assert(paired.recorded == valid.recorded && paired.scenario == valid.scenario)
    assert(compare(merged)?.scenario == nil)
    snapshot.events[1].owner = "other"
    assert(compare(snapshot)?.incomplete == true && compare(snapshot)?.scenario == nil)
    snapshot.events[1] = Event(date: date(8), model: "unsupported", counts: event(8).counts,
                               cumulative: 1, owner: scope)
    assert(compare(snapshot)?.scenario == nil)
    for bad in [
        "null", "[]", "{}", #"[{"startDate":"2026-03-08","tokens":-1}]"#,
        #"[{"startDate":"2026-02-29","tokens":1}]"#,
        #"[{"startDate":"2026-03-08","tokens":12},{"startDate":"2026-03-08","tokens":11}]"#,
        #"[{"startDate":"2026-03-08","tokens":3.5}]"#
    ] { assert((try? report(bad)) == nil) }
    let tooBig = try report(#"[{"startDate":"2026-03-08","tokens":9223372036854775807},{"startDate":"2026-03-09","tokens":1}]"#)
    assert(tooBig.compare(snapshot, period: cycle, activeScope: scope, paired: false) == nil)
    print("PASS • account dates, missing days, estimates, mixed accounts, deduplication and malformed reports")
}
