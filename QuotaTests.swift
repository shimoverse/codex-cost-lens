import Foundation

func testQuota() throws {
    let checked = Date(timeIntervalSince1970: 60_000)
    func report(_ used: Double, account: String = "first", window: Int = 10080,
                limit: String = "codex", until: Int = 65_000) throws -> AccountStatus {
        let payload = """
        {"accountId":"\(account)",
         "rateLimits":{"limitId":"\(limit)",
          "primary":{"usedPercent":\(used),"windowDurationMins":\(window),"resetsAt":\(until)}},
         "rateLimitResetCredits":{"availableCount":2}}
        """
        return try AccountStatus.parse(Data(payload.utf8), now: checked)
    }
    func display(_ status: AccountStatus?, age: Double = 0, online: Bool = true,
                 checking: Bool = false) -> QuotaDisplay {
        QuotaDisplay(online: online, checking: checking, report: status, now: checked.addingTimeInterval(age))
    }

    let first = try report(29)
    let second = try report(11, account: "second")
    assert(first.scope != second.scope)
    assert(display(first).accessibility.lowercased().contains("week"))
    assert(display(first).accessibility.contains("71"))
    assert(display(first).accessibility.contains("Codex"))
    assert(display(first).accessibility.contains("ChatGPT"))
    assert(display(first).title == "71%")
    assert(display(nil, checking: true).accessibility.contains("Codex"))
    assert(display(nil, checking: true).accessibility.contains("ChatGPT"))
    assert(display(first, checking: true).title == "71%")
    assert(display(second).title == "89%")
    assert(display(nil, checking: true).title == "…")
    assert(display(first, age: 299).title == "71%")
    assert(display(first, age: 300, checking: true).title == "…")

    // A generic or five-hour reading of 89% must never win over the 71% Codex weekly value.
    let mixed = """
    {"rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":11,"resetsAt":65000}},
     "rateLimitsByLimitId":{"codex":{"limitId":"codex",
       "primary":{"windowDurationMins":300,"usedPercent":11,"resetsAt":65000},
       "secondary":{"windowDurationMins":10080,"usedPercent":29,"resetsAt":65000}}}}
    """
    let mapped = try AccountStatus.parse(Data(mixed.utf8), now: checked)
    assert(display(mapped).title == "71%")

    let creditData = """
    {"accountId":"one","rateLimits":{"limitId":"codex","planType":"pro",
      "primary":{"windowDurationMins":10080,"usedPercent":33,"resetsAt":65000}},
      "rateLimitResetCredits":{"availableCount":1,"credits":[
        {"id":"private","grantedAt":44000,"expiresAt":67000,"status":"available"},
        {"id":"spent","grantedAt":42000,"status":"redeemed"},
        {"id":{},"grantedAt":"unknown","status":"unknown"}]}}
    """
    let details = try AccountStatus.parse(Data(creditData.utf8), now: checked, user: "test")
    assert(details.grants.count == 2 && details.grants.first?.key == digest("private"))
    assert(details.grants.first?.grantedAt == 44000 && details.grants.last?.status == "redeemed")
    assert(details.planType == "pro" && details.available == 1 && display(details).title == "67%")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let marker = folder.appendingPathComponent("account")
    try digest("other").write(to: marker, atomically: true, encoding: .utf8)
    assert(ResetHistory(for: details, now: checked, in: folder) == nil)
    try details.syncID!.write(to: marker, atomically: true, encoding: .utf8)
    assert(ResetHistory(for: details, now: checked, in: folder) != nil)
    assert(ResetHistory(for: details, now: checked.addingTimeInterval(301), in: folder) == nil)
    assert(ResetHistory(for: first, now: checked, in: folder) == nil)

    // Never calculate a past reset from the account's next scheduled date.
    assert(ResetHistory(for: details, now: checked, in: folder)?.last == nil)
    let file = folder.appendingPathComponent("last-reset.json")
    func observe(owner: String? = nil, before: Int = 54_000, after: Int = 55_800, from: Int = 46,
                 due: Int = 423_000, kind: String = "Early", redeemed: Bool? = nil) throws {
        var item: [String: Any] = ["before": before, "after": after, "from": from, "to": 100,
                                   "kind": kind, "due": due, "scope": owner ?? details.syncID!]
        if let redeemed { item["redeemed"] = redeemed }
        try JSONSerialization.data(withJSONObject: item).write(to: file)
    }
    func last() -> ResetHistory.Observation? {
        ResetHistory(for: details, now: checked, in: folder)?.last
    }
    try observe()
    assert(last()?.summary.contains("46% → 100%") == true)
    assert(last()?.help.contains("At least 4d 6h early") == true)
    assert(last()?.accessibility.contains("46% to 100%") == true)
    assert(ResetHistory(for: details, now: checked.addingTimeInterval(300), in: folder) == nil)
    try digest("other").write(to: marker, atomically: true, encoding: .utf8)
    assert(ResetHistory(for: details, now: checked, in: folder) == nil)
    try details.syncID!.write(to: marker, atomically: true, encoding: .utf8)
    try observe(owner: digest("other"))
    assert(last() == nil)
    try observe(after: 61_000)
    assert(last() == nil)
    try observe(before: 55_801)
    assert(last() == nil)
    try observe(from: 99)
    assert(last() == nil)
    try observe(due: 56_000)
    assert(last() == nil)
    try observe(kind: "Date change")
    assert(last() == nil)
    try observe(due: 55_000, kind: "Fits schedule")
    assert(last()?.help.contains("Fits schedule") == true)
    try observe(redeemed: true)
    assert(last()?.help.contains("Saved reset used") == true)
    try Data("{".utf8).write(to: file)
    assert(last() == nil)

    // The native view never needs a browser or even an HTML file.
    let dataFile = folder.appendingPathComponent("reset-history.json")
    func snapshot(_ scope: String, percent: Int = 83) throws {
        let data: [String: Any] = [
            "scope": scope, "state": "Checked", "updated": "Jan 1", "prediction": "Still learning",
            "reason": "Waiting", "start": "Jan 1", "alertMode": "on", "permission": "allowed",
            "at": 55000, "now": 56000, "trendStart": 40000, "early": 1, "fits": 0, "refills": 1,
            "trend": [["at": 55000, "left": percent, "segment": 1]],
            "events": [["Early","Jan 2","Jan 1","25% → 83%","Jan 8","Early",NSNull(),""]],
            "daily": [], "past": [], "older": [], "deltas": [], "credits": [], "alerts": []
        ]
        try JSONSerialization.data(withJSONObject: data).write(to: dataFile)
    }
    func dashboard() -> ResetHistory.Report? { ResetHistory(for: details, now: checked, in: folder)?.report }
    try snapshot(details.syncID!)
    assert(dashboard()?.trend.first?.left == 83 && dashboard()?.events.count == 1)
    // The old date can remain a possibility after an early refill. The
    // account's new date is authoritative and can invalidate the snapshot.
    try observe(due: 62_000)
    var sample = try JSONSerialization.jsonObject(with: Data(contentsOf: dataFile)) as! [String: Any]
    sample["at"] = 59_800
    sample["now"] = 59_900
    sample["due"] = 65_000
    sample["trend"] = [["at": 55_800, "left": 100, "segment": 1, "refill": true],
                       ["at": 59_800, "left": 83, "segment": 1, "refill": false]]
    sample["daily"] = [["1970-01-01","46% → 83%","","","Early","",""]]
    func journal() throws -> ResetHistory {
        try JSONSerialization.data(withJSONObject: sample).write(to: dataFile)
        return ResetHistory(for: details, now: checked, in: folder)!
    }
    let schedule = details.weekly!.resets
    let old = try journal()
    assert(old.nextPossible(at: checked, scheduled: schedule)?.start == 62_000)
    assert(old.nextPossible(at: checked, scheduled: nil) == nil)
    assert(old.nextPossible(at: checked.addingTimeInterval(2000), scheduled: schedule) == nil)
    assert(old.nextPossible(at: checked, scheduled: schedule.addingTimeInterval(900)) == nil)
    let prior: [String: Any] = ["start": 62_000, "end": 62_000, "source": "previous"]
    let personal: [String: Any] = ["start": 63_000, "end": 64_000, "source": "personal"]
    sample["outlook"] = [prior, personal]
    let enhanced = try journal()
    assert(enhanced.nextPossible(at: checked, scheduled: schedule)?.source == .previous)
    assert(enhanced.nextPossible(at: checked.addingTimeInterval(2000), scheduled: schedule)?.source == .personal)
    assert(enhanced.nextPossible(at: checked.addingTimeInterval(4000), scheduled: schedule) == nil)
    let days = enhanced.report!.balanceDays(at: checked, live: details.weekly)
    assert(days.count == 10 && days.dropLast().allSatisfy { $0.left == nil })
    assert(days.last?.refill == true && days.last?.left == 67)
    let logged = enhanced.report!.balanceDays(at: checked, live: nil)
    assert(logged.last?.left == 83 && logged.last?.refill == true)
    let zero = WeeklyUsage(used: 100, recorded: checked, resets: schedule)
    assert(enhanced.report!.balanceDays(at: checked, live: zero).last?.left == 0)
    sample["outlook"] = [prior]
    try observe(due: 55_000, kind: "Fits schedule")
    let scheduledRefill = try journal()
    assert(scheduledRefill.nextPossible(at: checked, scheduled: schedule) == nil)
    print("PASS • prior deadlines, estimate expiry, live schedule changes and daily refill bars")

    try snapshot(digest("other"))
    assert(dashboard() == nil)
    try snapshot(details.syncID!, percent: 150)
    assert(dashboard() == nil)
    try Data("{".utf8).write(to: dataFile)
    assert(dashboard() == nil)

    let history = folder.appendingPathComponent("rollout-sample.jsonl")
    let reading = """
    {"timestamp":"2020-01-01T00:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","plan_type":"pro","secondary":{"window_minutes":10080,"used_percent":20,"resets_at":1578000000}}}}
    """
    let session = """
    {"timestamp":"2020-01-01T00:00:00Z","type":"session_meta","payload":{"model_provider":"openai","creator_user_id":"test","creator_account_id":"one","account_scoped":true}}
    """
    let legacy = """
    {"timestamp":"2020-01-01T00:00:00Z","type":"session_meta","payload":{"model_provider":"openai"}}
    """
    let lines = [reading, session, reading, reading.replacingOccurrences(of: "10080", with: "300"),
                 reading.replacingOccurrences(of: "codex", with: "other"),
                 session.replacingOccurrences(of: "true", with: "false"), reading, legacy, reading]
    try (lines.joined(separator: "\n") + "\n").write(to: history, atomically: true, encoding: .utf8)
    var owners: [String?] = []
    let complete = readWeeklyHistory(history) { point, scope, plan in
        assert(point.remaining == 80 && plan == "pro")
        owners.append(scope)
    }
    assert(complete && owners == [details.syncID, nil])

    let short = try report(29, until: 60_015)
    assert(display(short, age: 14).title == "71%")
    for unavailable in [
        display(nil), display(first, age: -1), display(first, age: 300),
        display(short, age: 15), display(first, online: false),
        display(try report(2, window: 300)), display(try report(2, limit: "other")),
        display(try report(-1)), display(try report(101))
    ] {
        assert(unavailable.title == "—" && unavailable.percentage == nil)
        assert(unavailable.accessibility.contains("Codex"))
    }

    for (used, expected) in [(0.0, "100%"), (100, "0%"), (29, "71%"), (24.5, "75.5%"),
                             (99.99, "<0.1%"), (0.01, ">99.9%"), (99.9, "0.1%"), (0.1, "99.9%")] {
        let current = display(try report(used))
        assert(current.title == current.percentage)
        assert(current.title.replacingOccurrences(of: ",", with: ".") == expected,
               "Expected \(expected) for \(used) used, got \(current.title)")
    }
    print("PASS • weekly title, account changes, precision, refresh, reset cutoff and unavailable data")
}
