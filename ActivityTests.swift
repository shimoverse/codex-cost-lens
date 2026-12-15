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
    let windows = Snapshot(date: now).windows(8, calendar: calendar)
    let cycle = windows[0]
    // Calendar boundaries span a DST change. Keep reported zeroes, omit
    // unreported days, and ignore duplicate, preceding and future dates.
    let summary = data.summary(period: cycle, through: now, activeScope: scope)!
    assert(summary.total == 200_000 && summary.days.map(\.tokens) == [50_000, 150_000])
    assert(summary.days.map(\.date) == [10, 8].map { calendar.startOfDay(for: date($0)) })
    assert(data.summary(period: cycle, through: now, activeScope: "other") == nil)
    assert(data.summary(period: windows[5], through: now, activeScope: scope) == nil)
    let zero = try report(#"[{"startDate":"2026-03-08","tokens":0}]"#)
    let empty = zero.summary(period: cycle, through: now, activeScope: scope)
    assert(empty?.total == 0 && empty?.days.count == 1)
    let large = try report(#"[{"startDate":"2026-03-10","tokens":3250000000},{"startDate":"2026-03-12","tokens":2500000000}]"#)
    assert(large.summary(period: cycle, through: now, activeScope: scope)?.total == 5_750_000_000)
    for bad in [
        "null", "[]", "{}", #"[{"startDate":"2026-03-08","tokens":-1}]"#,
        #"[{"startDate":"2026-02-29","tokens":1}]"#,
        #"[{"startDate":"2026-03-08","tokens":12},{"startDate":"2026-03-08","tokens":11}]"#,
        #"[{"startDate":"2026-03-08","tokens":3.5}]"#
    ] { assert((try? report(bad)) == nil) }
    let tooBig = try report(#"[{"startDate":"2026-03-08","tokens":9223372036854775807},{"startDate":"2026-03-09","tokens":1}]"#)
    assert(tooBig.summary(period: cycle, through: now, activeScope: scope) == nil)
    let suite = "CostLensHistoryTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = ActivityHistory(defaults)
    let initial = try AccountActivity(Data(#"{"dailyUsageBuckets":[{"startDate":"2026-03-07","tokens":999},{"startDate":"2026-03-08","tokens":56},{"startDate":"2026-03-09","tokens":77},{"startDate":"2026-03-13","tokens":8}],"note":"secret marker"}"#.utf8),
                                      scope: scope, checked: date(11))
    let corrected = try AccountActivity(Data(#"{"dailyUsageBuckets":[{"startDate":"2026-03-09","tokens":0},{"startDate":"2026-03-12","tokens":92}]}"#.utf8),
                                        scope: scope, checked: now)
    func total(_ history: AccountActivity?) -> Int64? {
        history?.summary(period: cycle, through: now, activeScope: scope)?.total
    }
    assert(total(history.update(initial, scope: scope, now: now, calendar: calendar)) == 133)
    assert(total(history.update(corrected, scope: scope, now: now, calendar: calendar)) == 148)
    assert(total(history.update(corrected, scope: scope, now: now, calendar: calendar)) == 148)
    assert(total(history.update(initial, scope: scope, now: now, calendar: calendar)) == 148)
    assert(history.update(corrected, scope: "wrong", now: now, calendar: calendar) == nil)
    let relaunched = ActivityHistory(defaults)
    let held = relaunched.read(scope: scope, now: now, calendar: calendar)
    assert(total(held) == 148 && held?.checked == now)
    assert(held?.summary(period: cycle, through: date(13), activeScope: scope)?.total == 148)
    assert(defaults.data(forKey: "accountDaily.v1")?.range(of: Data("secret marker".utf8)) == nil)
    let day135 = calendar.date(byAdding: .day, value: 134, to: now)!
    assert(total(relaunched.read(scope: scope, now: day135, calendar: calendar)) == 92)
    assert(total(relaunched.read(scope: scope, now: now, calendar: calendar)) == 92)
    assert(relaunched.read(scope: scope, now: calendar.date(byAdding: .day, value: 1, to: day135)!, calendar: calendar) == nil)
    _ = history.update(corrected, scope: scope, now: now, calendar: calendar)
    assert(history.read(scope: syncScope("person", "another")!, now: now, calendar: calendar) == nil)
    assert(history.read(scope: scope, now: now, calendar: calendar) == nil)
    _ = history.update(initial, scope: scope, now: now, calendar: calendar)
    history.clear()
    assert(history.read(scope: scope, now: now, calendar: calendar) == nil)
    print("PASS • account history across restarts, corrections, replay, 135-day retention, clearing and workspace switches")
    print("PASS • daily totals, account isolation, missing days, duplicate dates, overflow and malformed reports")
}
