import Foundation

func testWorkSync() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let midnight = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
    let now = midnight.addingTimeInterval(6 * 3600)
    let owner = syncScope("person", "workspace")!
    let other = syncScope("person", "other-workspace")!
    let host = UUID(), peer = UUID()
    let label = ChatLabel(id: "private-thread", projectID: "private-path",
                          projectName: "private-project", title: "private-title")
    func counts(_ input: Int = 10000, _ reads: Int? = 6000, _ writes: Int? = 1000,
                _ output: Int = 750, _ total: Int? = nil) -> Counts {
        Counts(input_tokens: input, cached_input_tokens: reads, cache_write_input_tokens: writes,
               output_tokens: output, total_tokens: total)
    }
    func call(_ id: String, at date: Date, model: String = "gpt-6.3-astra", usage: Counts? = nil) -> Event {
        Event(date: date, model: model, counts: usage ?? counts(), cumulative: 10750,
              identity: digest(id), owner: owner)
    }
    func expect(_ value: Double, _ expected: Double) {
        precondition(abs(value - expected) < 1e-10, "Expected \(expected), got \(value)")
    }

    // An old-format request rounds to midnight in the transmitted record.
    // The second Mac supplies its confirmed Fast tier. It is still one bill.
    let before = call("before", at: midnight.addingTimeInterval(-1))
    var first = call("first", at: midnight.addingTimeInterval(-0.0002))
    first.localIdentity = digest("reconstructed")
    let next = call("next", at: now.addingTimeInterval(-1), usage: counts(10000, 6000, nil, 750, 10750))
    let remote = call("remote", at: now)
    let unlinked = call("unlinked", at: now)
    var hermes = call("hermes", at: now)
    hermes.hermes = true
    hermes.owner = nil
    var local = Snapshot(events: [before, first, next, unlinked, hermes], date: now)
    let plain = try SyncBatch(local, device: host, scope: owner, includeHermes: true)
    for event in [before, first, next] { local.chatLabels[event.billingKey] = label }
    let own = try SyncBatch(local, device: host, scope: owner, includeHermes: true)
    precondition(plain.bytes == own.bytes && plain.cacheVersion == own.cacheVersion)
    let encoded = try PropertyListEncoder().encode(own)
    precondition(encoded.range(of: Data("private-".utf8)) == nil)
    var upgraded = first
    upgraded.speed = .fast
    upgraded.effort = .high
    upgraded.reasoningTokens = 150
    let second = try SyncBatch(Snapshot(events: [upgraded, remote], date: now), device: peer,
                               scope: owner, includeHermes: false)
    var combined = try SyncBatch.combined([second, own, second], now: now, weekly: nil)
    precondition(combined.events.count == 6 && combined.chatLabels.isEmpty)
    let original = combined.windows(8, calendar: calendar)
    combined.chatLabels = combined.matchingLocalChats(from: local, scope: owner)
    precondition(combined.chatLabels.count == 3)
    let windows = combined.windows(8, calendar: calendar)
    for (period, baseline) in zip(windows, original) {
        precondition(period.total == baseline.total && period.requests == baseline.requests)
        expect(period.work.chats.reduce(0) { $0 + $1.total }, period.work.total)
        expect(period.work.projects.reduce(0) { $0 + $1.total }, period.work.total)
    }
    var today = windows[MenuPeriod.today.rawValue]
    precondition(today.requests == 5 && today.work.requests == 2 && today.confirmedFast == 1)
    precondition(today.work.projects.count == 1 && today.work.chats.count == 1)
    precondition(today.work.chats[0].name == label.title && today.work.chats[0].last == next.date)
    precondition(today.work.projects[0].chats[0].requests == 2)
    // Fast $0.1328 plus Standard $0.0644 when there is no cache write.
    expect(today.work.total, 0.1972)
    expect(today.total - today.work.total, 3 * 0.0664)
    precondition(today.hermesRequests == 1 && today.unmatchedRequests == 2)
    expect(today.hermesCost, 0.0664)
    expect(today.unmatchedCost, 2 * 0.0664)
    let archive = combined.windows(8, calendar: calendar, includeArchive: true).last!
    precondition(archive.dayCount == 135 && archive.requests == 6 && archive.work.requests == 3)
    expect(archive.total, archive.work.total + archive.hermesCost + archive.unmatchedCost)
    let points = archive.dailyCosts
    precondition(points.count == 135 && points.dropLast(2).allSatisfy { $0.requests == 0 && $0.total == 0 })
    precondition(points[134].date == midnight && points[134].requests == 5 && points[134].tokens == 53_750)
    expect(points[134].recordedCost, 0.1972 + 3 * 0.0664)
    expect(points[133].total, 0.0664)
    expect(points.reduce(0) { $0 + $1.total }, archive.estimateTotal)
    var older = local
    older.events = [-135, -134, -31, -1, 1].map { delta in
        call("day-\(delta)", at: calendar.date(byAdding: .day, value: delta, to: now)!)
    }
    for event in older.events { older.chatLabels[event.billingKey] = label }
    let ranges = older.estimatedWindows(8, calendar: calendar, activity: nil, scope: owner,
                                         now: now, includeArchive: true)
    precondition(ranges.count == 7 && ranges[4].work.requests == 1 && ranges[6].work.requests == 3)
    expect(ranges[6].work.chats.first!.total, 3 * 0.0664)
    expect(windows[MenuPeriod.current.rawValue].work.total, today.work.total)
    expect(windows[MenuPeriod.previous.rawValue].work.total, 0.0664)
    expect(windows[MenuPeriod.rolling.rawValue].work.total, today.work.total + 0.0664)
    today.history = HistoryEstimate(tokensByDay: [midnight: 1500000], ratePerMillion: 3, sampleRequests: 150)
    expect(today.estimateTotal, 0.1972 + 3 * 0.0664 + 4.5)
    expect(today.work.total, 0.1972)

    // A shared request ID alone is insufficient. Do not admit even a
    // plausible local label if one of the transmitted fields disagrees.
    let isolated = Snapshot(events: [combined.events.first { $0.speed == .fast }!], date: now)
    func matches(_ candidate: Event, scope: String = owner) -> Bool {
        var source = Snapshot(events: [candidate], date: now)
        source.chatLabels[candidate.billingKey] = label
        return !isolated.matchingLocalChats(from: source, scope: scope).isEmpty
    }
    precondition(matches(first) && !matches(first, scope: other) && !matches(first, scope: ""))
    precondition(!matches(call("first", at: first.date.addingTimeInterval(-0.002))))
    precondition(!matches(call("first", at: first.date, model: "gpt-6.2-astra")))
    for usage in [counts(10001), counts(10000, 5999), counts(10000, 6000, 999),
                  counts(10000, 6000, 1000, 749), counts(10000, 6000, 1000, 750, 9)] {
        precondition(!matches(call("first", at: first.date, usage: usage)))
    }
    var candidate = first
    candidate.owner = nil
    precondition(!matches(candidate))
    candidate.owner = other
    precondition(!matches(candidate))
    candidate = first
    candidate.hermes = true
    precondition(!matches(candidate))
    candidate = first
    candidate.identity = String(first.identity.prefix(32)) + String(repeating: "z", count: 32)
    precondition(!matches(candidate))
    // Two genuine local candidates sharing a wire ID must stay unmatched,
    // even when one has no name. Never choose based on scan order.
    var collision = first
    collision.localIdentity = nil
    collision.identity = String(first.identity.prefix(32)) + String(repeating: "a", count: 32)
    local.events.append(collision)
    precondition(isolated.matchingLocalChats(from: local, scope: owner).isEmpty)
    local.chatLabels[collision.billingKey] = label
    local.events.reverse()
    precondition(isolated.matchingLocalChats(from: local, scope: owner).isEmpty)

    // Unsupported, future and wrong-workspace events never add chat cost.
    let unknown = call("unknown", at: now, model: "missing")
    let future = call("future", at: now.addingTimeInterval(1))
    var mixed = Snapshot(events: [before, unknown, future], date: now)
    for event in mixed.events { mixed.chatLabels[event.billingKey] = label }
    let allowed = mixed.localView(online: true, scope: owner).windows(8, calendar: calendar)[4]
    precondition(allowed.unknown == 1 && allowed.work.requests == 1)
    precondition(allowed.dailyCosts.reduce(0) { $0 + $1.tokens } == 10_750)
    expect(allowed.work.total, 0.0664)
    for workspace in [nil, other] {
        let view = mixed.localView(online: true, scope: workspace)
        let hidden = view.windows(8, calendar: calendar)[4]
        precondition(hidden.work.chats.isEmpty && hidden.dailyCosts.allSatisfy { $0.tokens == 0 && $0.total == 0 })
    }
    print("PASS • private chat labels, merged pricing, unique matches, billing boundaries and history")
}
