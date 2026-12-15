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
