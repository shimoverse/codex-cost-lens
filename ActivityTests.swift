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
    print("PASS • daily totals, account isolation, missing days, duplicate dates, overflow and malformed reports")
}
