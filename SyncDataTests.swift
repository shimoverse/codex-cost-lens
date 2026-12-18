import Foundation

func testSyncData(_ directory: URL) throws {
    let fm = FileManager.default
    let root = directory.appendingPathComponent("sync-tests-" + UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let plain = root.appendingPathComponent("first/sessions/rollout-first.jsonl")
    let packed = root.appendingPathComponent("second/archived_sessions/rollout-copy.jsonl.zst")
    let mixed = root.appendingPathComponent("mixed/sessions")
    for folder in [plain.deletingLastPathComponent(), packed.deletingLastPathComponent(), root.appendingPathComponent("second/sessions"), mixed] {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let now = Date()
    let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(-5))
    let owner = syncScope("sample-person", "sample-workspace")!
    assert(syncScope("", "sample-workspace") == nil && syncScope("sample-person", nil) == nil)
    assert(syncScope(" ", "sample-workspace") == nil && syncScope("user", "bad\0id") == nil)
    let host = UUID(), peer = UUID()
    func fixture(_ turn: String) -> String {
        """
        {"timestamp":"\(stamp)","type":"session_meta","payload":{"id":"sample-session","creator_user_id":"sample-person","creator_account_id":"sample-workspace","model_provider":"openai","account_scoped":true,"cwd":"private-marker"}}
        {"timestamp":"\(stamp)","type":"turn_context","payload":{"turn_id":"\(turn)","model":"gpt-6.2-sol"}}
        {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":800,"output_tokens":80},"last_token_usage":{"input_tokens":800,"cached_input_tokens":100,"cache_write_input_tokens":10,"output_tokens":80}}}}

        """
    }
    func rejected(_ operation: () throws -> Void) {
        do {
            try operation()
            assertionFailure("Expected invalid sync data to be rejected")
        } catch {}
    }

    // Run both formats through the actual C line filter and the Swift scanner.
    let original = fixture("turn-first")
    try Data(original.utf8).write(to: plain)
    let zstd = Process()
    let prefix = ProcessInfo.processInfo.environment["ZSTD_ROOT"] ?? "/opt/homebrew/opt/zstd"
    zstd.executableURL = URL(fileURLWithPath: prefix).appendingPathComponent("bin/zstd")
    zstd.arguments = ["-q", "-f", "-o", packed.path, plain.path]
    try zstd.run()
    zstd.waitUntilExit()
    assert(zstd.terminationStatus == 0)
    let a = Scanner().scan(root: root.appendingPathComponent("first"))
    let b = Scanner().scan(root: root.appendingPathComponent("second"))
    assert(a.events.count == 1 && a.events == b.events && a.events[0].owner == owner)
    let event = a.events[0]
    assert(event.identity.count == 64 && a.issues == 0 && b.issues == 0)
    let first = try SyncBatch(a, device: host, scope: owner, includeHermes: false)
    let copy = try SyncBatch(b, device: peer, scope: owner, includeHermes: false)
    assert(!first.partial && first.bytes?.count == SyncBatch.width && first.version == copy.version)
    let wire = try PropertyListEncoder().encode(first)
    for marker in ["sample-person", "sample-workspace", "private-marker", "turn-first", owner] {
        assert(wire.range(of: Data(marker.utf8)) == nil)
    }
    let replay = try SyncBatch.combined([first, copy, copy], now: now, weekly: nil)
    assert(replay.events.count == 1 && replay.windows(1)[4].total == a.windows(1)[4].total)
    assert(replay.events[0].counts.cache_write_input_tokens == 10)

    // The same older request may reappear with formerly omitted zeros and
    // totals filled in. Cover both copied files and a later status replay.
    let replayRoot = root.appendingPathComponent("formatted")
    let logs = replayRoot.appendingPathComponent("sessions")
    try fm.createDirectory(at: logs, withIntermediateDirectories: true)
    let older = original.replacingOccurrences(of: #","account_scoped":true"#, with: "")
        .replacingOccurrences(of: #","cache_write_input_tokens":10"#, with: "")
    let zeros = older.replacingOccurrences(of: #""output_tokens":80"#,
        with: #""output_tokens":80,"cache_write_input_tokens":0"#)
    let totals = zeros.replacingOccurrences(of: #""output_tokens":80"#,
        with: #""output_tokens":80,"total_tokens":880"#)
    let later = ISO8601DateFormatter().string(from: now.addingTimeInterval(-2))
    let repeated = String(zeros.split(separator: "\n").last!).replacingOccurrences(of: stamp, with: later)
    try Data((older + repeated + "\n").utf8).write(to: logs.appendingPathComponent("rollout-original.jsonl"))
    try Data(zeros.utf8).write(to: logs.appendingPathComponent("rollout-zero.jsonl"))
    try Data(totals.utf8).write(to: logs.appendingPathComponent("rollout-total.jsonl"))
    let once = Scanner().scan(root: replayRoot)
    let standalonePrice = once.windows(1)[4]
    precondition(once.issues == 0 && standalonePrice.requests == 1 && abs(standalonePrice.total - 0.00221) < 1e-10,
                 "One request with equivalent counter formats was priced \(standalonePrice.requests) times")
    let duplicateBatch = try SyncBatch(once, device: host, scope: owner, includeHermes: false)
    // A Mac still on 0.7.0 uses the cumulative input count as a fallback.
    // Its previously synced copy must continue to match after upgrading.
    var oldEvent = once.events[0]
    oldEvent.identity = digest("turn-first|\(stamp)|800")
    oldEvent.localIdentity = nil
    let oldBatch = try SyncBatch(Snapshot(events: [oldEvent], date: now), device: peer, scope: owner, includeHermes: false)
    precondition(duplicateBatch.version == oldBatch.version)
    let combined = try SyncBatch.combined([duplicateBatch,oldBatch], now:now, weekly:nil)
    for snapshot in [once,combined] {
        let tokens = snapshot.events.reduce(0) { $0 + $1.counts.input_tokens + $1.counts.output_tokens }
        precondition(tokens == 880 && snapshot.windows(1)[4].total == standalonePrice.total)
    }

    // Old and new clients keep the same baseline bytes, price and request ID.
    var priced = event
    priced.effort = .xhigh
    priced.reasoningTokens = 55
    let enriched = try SyncBatch(Snapshot(events:[priced], date:now), device:peer, scope:owner, includeHermes:false)
    assert(enriched.version == copy.version && enriched.cacheVersion != copy.cacheVersion)
    assert(enriched.details?.count == 5 && enriched.bytes == copy.bytes)
    let upgrade = enriched.sending(ifNewTo: copy.cacheVersion)
    assert(upgrade.bytes == nil && upgrade.details != nil)
    let upgraded = try upgrade.restored(from: copy)
    let unchanged = enriched.sending(ifNewTo: upgraded.cacheVersion)
    assert(unchanged.bytes == nil && unchanged.details == nil)
    let cached = try unchanged.restored(from: upgraded)
    let tracked = try SyncBatch.combined([first, cached], now: now, weekly: nil).windows(1)[4]
    assert(tracked.requests == 1 && tracked.total == replay.windows(1)[4].total)
    assert(tracked.efforts[.xhigh]?.reasoningTokens == 55)
    assert(replay.windows(1)[4].efforts[.unreported]?.reported == 0)
    var broken = enriched
    for data in [Data([1,2]), Data([255,0,0,0,81])] {
        broken.details = data
        let safe = try broken.restored(from: nil).events()
        assert(safe.count == 1 && safe[0].validReasoning == nil && safe[0].effort == .unreported)
    }
    let serialized = try PropertyListEncoder().encode(enriched)
    let roundTrip = try PropertyListDecoder().decode(SyncBatch.self, from: serialized)
    assert(roundTrip.details == enriched.details && roundTrip.cacheVersion == enriched.cacheVersion)
    try testPricingSync(event: priced, owner: owner, original: enriched, now: now)
    try testOpenClawSync(event: priced, owner: owner, original: enriched, now: now)

    // Different people, workspaces and unverified sessions are excluded. A separate
    // turn with the very same timestamp and token counts is still a separate call.
    func legacy(_ id: String) -> String {
        fixture(id).replacingOccurrences(of: #","account_scoped":true"#, with: "")
    }
    let fixtures = [
        fixture("turn-second"),
        fixture("other-person").replacingOccurrences(of: "sample-person", with: "another-person"),
        fixture("other-workspace").replacingOccurrences(of: "sample-workspace", with: "another-workspace"),
        fixture("unscoped").replacingOccurrences(of: "true", with: "false"),
        legacy("legacy"),
        legacy("legacy-other-person").replacingOccurrences(of: "sample-person", with: "another-person"),
        legacy("legacy-other-workspace").replacingOccurrences(of: "sample-workspace", with: "other-workspace"),
        legacy("legacy-blank").replacingOccurrences(of: "sample-workspace", with: ""),
        legacy("legacy-no-owner").replacingOccurrences(of: #""creator_user_id":"sample-person","#, with: ""),
        legacy("legacy-provider").replacingOccurrences(of: "openai", with: "other"),
        fixture("invalid-flag").replacingOccurrences(of: "true", with: "null"),
        fixture("bad-type").replacingOccurrences(of: "true", with: "1"),
        fixture("other-provider").replacingOccurrences(of: "openai", with: "other")
    ]
    for (i, text) in fixtures.enumerated() {
        try Data(text.utf8).write(to: mixed.appendingPathComponent("rollout-\(i).jsonl"))
    }
    let local = Scanner().scan(root: mixed.deletingLastPathComponent())
    assert(local.events.count == fixtures.count)
    let updated = try SyncBatch(local, device: peer, scope: owner, includeHermes: false)
    assert(updated.partial && updated.bytes?.count == 2 * SyncBatch.width && updated.version != copy.version)
    assert(local.events.filter { $0.owner == owner }.count == 2)
    let merged = try SyncBatch.combined([first, updated], now: now, weekly: nil)
    assert(merged.events.count == 3 && merged.issues == 1)
    assert(abs(merged.windows(1)[4].total - 3 * replay.windows(1)[4].total) < 1e-10)
    let skipped = updated.sending(ifNewTo: updated.version)
    assert(skipped.bytes == nil && updated.sending(ifNewTo: copy.version).bytes != nil)
    let restored = try skipped.restored(from: updated)
    assert(restored.bytes == updated.bytes)
    rejected { _ = try skipped.restored(from: copy) }
    rejected { _ = try first.sending(ifNewTo: copy.version).restored(from: copy) }
    var bad = first
    bad.bytes![0] = 0
    rejected { _ = try bad.restored(from: nil) }
    rejected { _ = try bad.events() }
    bad.bytes = Data([0])
    rejected { _ = try bad.events() }
    rejected { _ = try first.restored(from: nil, now: now.addingTimeInterval(-600)) }

    var direct = event
    direct.hermes = true
    direct.owner = nil
    direct.identity = digest("sample-hermes-request")
    let sample = Snapshot(events: [event, direct], date: now)
    let off = try SyncBatch(sample, device: host, scope: owner, includeHermes: false)
    let on = try SyncBatch(sample, device: host, scope: owner, includeHermes: true)
    let read = try on.events()
    assert(off.version == first.version && read.count == 2 && read[1].hermes)
    direct.identity = String(repeating: "z", count: 64)
    let malformed = try SyncBatch(Snapshot(events: [direct]), device: host, scope: owner, includeHermes: true)
    assert(malformed.partial && malformed.bytes?.isEmpty == true)

    let store = SyncStore(folder: root.appendingPathComponent("private"))
    let plan = Plan(day: 31, price: 20)
    var state = SyncState(id: host, primary: host, owner: owner, secrets: [peer: Data(count: 16)],
                          sources: [copy], plan: plan, zone: "America/Los_Angeles", includeHermes: false)
    try store.save(state)
    state.sources = [updated]
    try store.save(state)
    let disk = try store.load()!
    assert(disk.hosting && disk.owner == owner && disk.plan == plan && disk.calendar.timeZone.identifier == state.zone)
    assert(disk.sources.count == 1 && disk.sources[0].bytes == updated.bytes)
    let file = try fm.contentsOfDirectory(at: store.folder, includingPropertiesForKeys: nil).first!
    for (url, mode) in [(store.folder, 0o700), (file, 0o600)] {
        let attributes = try fm.attributesOfItem(atPath: url.path)
        assert(attributes[.posixPermissions] as? Int == mode)
    }
    state.sources = [copy, updated]
    rejected { try store.save(state) }
    state.sources = [first]
    rejected { try store.save(state) }
    state.sources = [updated]
    state.secrets.removeAll()
    rejected { try store.save(state) }
    let linked = SyncStore(folder: root.appendingPathComponent("link"))
    try fm.createSymbolicLink(at: linked.folder, withDestinationURL: store.folder)
    rejected { _ = try linked.load() }
    rejected { try linked.save(nil) }
    assert(fm.fileExists(atPath: file.path))
    try store.save(nil)
    let forgotten = try store.load()
    assert(forgotten == nil)
    print("PASS • owner filtering, duplicate archives, independent turns, replay, malformed data and private storage")
}

private func testOpenClawSync(event: Event, owner: String, original: SyncBatch, now: Date) throws {
    let midnight = Calendar.billing.startOfDay(for: now)
    let first = OpenClawDay(date: midnight, tokens: 1_500, cost: 0.002)
    let revised = OpenClawDay(date: midnight, tokens: 2_100, cost: 0.004)
    let expired = OpenClawDay(date: midnight.addingTimeInterval(-140 * 86400), tokens: 1, cost: 0.1)
    let local = Snapshot(events: [event], date: now, openClaw: [expired, first])
    let off = try SyncBatch(local, device: original.device, scope: owner, includeHermes: true)
    let on = try SyncBatch(local, device: original.device, scope: owner, includeHermes: false, includeOpenClaw: true)
    assert(off.openClaw == nil && on.openClaw == [first])
    assert(on.bytes == original.bytes && on.details == original.details && on.cacheVersion == off.cacheVersion)
    let wire = try PropertyListEncoder().encode(on)
    let fields = try PropertyListSerialization.propertyList(from: wire, format: nil) as! [String: Any]
    let rows = fields["openClaw"] as! [[String: Any]]
    assert(rows.count == 1 && Set(rows[0].keys) == ["date", "tokens", "cost"])
    let peer = UUID()
    let other = try SyncBatch(Snapshot(date: now, openClaw: [first]), device: peer, scope: owner,
                              includeHermes: false, includeOpenClaw: true)
    for own in [off, on] {
        let together = try SyncBatch.combined([own, other, other], local: local, scope: owner, device: original.device)
        assert(together.openClaw == [first, first])
        let displayed = OpenClawDay.grouped(together.openClaw, in: together.windows(1)[4])
        assert(displayed == [OpenClawDay(date: midnight, tokens: 3000, cost: 0.004)])
        assert(together.events.count == 1 && together.windows(1)[4].total == local.windows(1)[4].total)
    }
    var changed = on
    changed.openClaw = [revised]
    var cached = off
    for next in [on, on, changed, off, on, original] {
        let delta = next.sending(ifNewTo: cached.cacheVersion)
        assert(delta.bytes == nil && delta.details == nil && delta.openClaw == next.openClaw)
        cached = try delta.restored(from: cached, now: now)
        assert(cached.openClaw == next.openClaw && cached.details == original.details && cached.bytes == original.bytes)
    }
    for invalid in [[], [first, first], [expired], [OpenClawDay(date: midnight, tokens: 1, cost: .infinity)],
                    [OpenClawDay(date: midnight, tokens: 1, cost: -1)], [OpenClawDay(date: midnight, tokens: 0, cost: 1)],
                    [OpenClawDay(date: midnight, tokens: Int.max, cost: 1)],
                    [OpenClawDay(date: midnight.addingTimeInterval(86400), tokens: 1, cost: 1)]] {
        var malformed = on
        malformed.openClaw = invalid
        assert((try? malformed.restored(from: nil, now: now)) == nil)
        assert((try? SyncBatch.combined([malformed], now: now, weekly: nil)) == nil)
    }
    print("PASS • opt-in OpenClaw day totals, repeated reports, legacy withdrawal, validation and unchanged Codex cost")
}

private func testPricingSync(event: Event, owner: String, original: SyncBatch, now: Date) throws {
    let peer = UUID()
    let action = ToolEvent(date: event.date, kind: .search, identity: digest("search-marker"), owner: owner)
    let image = ToolEvent(date: event.date, kind: .image, identity: digest("image-marker"), owner: owner)
    func batch(_ speed: ServedSpeed, _ tools: [ToolEvent], device: UUID? = nil) throws -> SyncBatch {
        var change = event
        change.speed = speed
        return try SyncBatch(Snapshot(events: [change], date: now, tools: tools), device: device ?? original.device,
                             scope: owner, includeHermes: false)
    }
    let fast = try batch(.fast, [action, image])
    let copy = try batch(.unknown, [action, image], device: peer)
    let standard = try batch(.standard, [action], device: peer)
    let priced = try batch(.fast, [])
    // The original binary payload and optional effort rows must still be usable
    // by readers that know nothing about service tiers or tool receipts.
    assert(fast.bytes == original.bytes && fast.details == original.details && fast.version == original.version)
    assert(Set([original, fast, copy, standard, priced].map(\.cacheVersion)).count == 5)
    let packed = try PropertyListEncoder().encode(fast)
    for marker in [owner, "search-marker", "image-marker", "sample-person", "sample-workspace"] {
        assert(packed.range(of: Data(marker.utf8)) == nil)
    }
    var wire = try PropertyListSerialization.propertyList(from: packed, format: nil) as! [String:Any]
    wire.removeValue(forKey: "speeds")
    wire.removeValue(forKey: "actions")
    let legacy = try PropertyListDecoder().decode(SyncBatch.self, from:
        PropertyListSerialization.data(fromPropertyList: wire, format: .binary, options: 0))
    let prior = try SyncBatch.combined([legacy], now: now, weekly: nil).windows(1)[4]
    assert(prior.requests == 1 && prior.confirmedFast == 0 && prior.total == prior.standardTotal)
    assert(prior.searchCount == 0 && prior.imageCount == 0 && prior.efforts[.xhigh]?.reasoningTokens == 55)

    // Unknown delivery can be enriched. A conflict must revert to Standard in
    // either source order, even if an additional copy repeats the Fast claim.
    let enriched = try SyncBatch.combined([fast, copy, copy], now: now, weekly: nil)
    let period = enriched.windows(1)[4]
    assert(period.requests == 1 && period.confirmedFast == 1 && period.total == prior.fastTotal)
    assert(period.searchCount == 1 && period.imageCount == 1 && period.total > prior.total)
    assert(enriched.tools.count == 2 && enriched.tools.allSatisfy { $0.owner == nil })
    let wrongKind = ToolEvent(date: event.date, kind: .image, identity: action.identity, owner: owner)
    let inconsistent = try batch(.unknown, [wrongKind], device: peer)
    let quarantined = try SyncBatch.combined([fast, inconsistent, fast], now: now, weekly: nil).windows(1)[4]
    assert(quarantined.searchCount == 0 && quarantined.imageCount == 1 && quarantined.total == period.total)
    let opposite = try batch(.standard, [], device: original.device)
    let otherFast = try batch(.fast, [], device: peer)
    for sources in [[fast, standard, fast], [opposite, otherFast, otherFast]] {
        let mixed = try SyncBatch.combined(sources, now: now, weekly: nil)
        let actual = mixed.windows(1)[4]
        assert(mixed.events.count == 1 && mixed.events[0].speed == .conflict)
        assert(actual.confirmedFast == 0 && actual.total == prior.total)
    }
    // Exercise a real sequence of tier-only and tool-only changes, in both
    // directions. The protocol must remove details too, not carry stale charges.
    var stored = legacy
    for current in [fast, fast, priced, original, fast, legacy] {
        let delta = current.sending(ifNewTo: stored.cacheVersion)
        if current.cacheVersion == stored.cacheVersion {
            assert(delta.bytes == nil && delta.details == nil && delta.speeds == nil && delta.actions == nil)
        }
        stored = try delta.restored(from: stored, now: now)
        assert(stored.cacheVersion == current.cacheVersion && stored.bytes == current.bytes)
        assert(stored.speeds == current.speeds && stored.actions == current.actions)
    }
    // A tool can be detected on a day without any model counter. Only matched
    // owner/workspace and time checks permit it to be shared. No model dollars.
    let foreign = ToolEvent(date: event.date, kind: .search, identity: digest("foreign"), owner: "other")
    let unknown = ToolEvent(date: event.date, kind: .search, identity: digest("unverified"), owner: nil)
    let future = ToolEvent(date: now.addingTimeInterval(60), kind: .image, identity: digest("future"), owner: owner)
    let old = ToolEvent(date: now.addingTimeInterval(-140 * 86400), kind: .image, identity: digest("old"), owner: owner)
    let onlyTools = try SyncBatch(Snapshot(date: now, tools: [action, foreign, unknown, future, old]), device: peer,
                                  scope: owner, includeHermes: false)
    assert(onlyTools.actions?.count == 82 && onlyTools.bytes?.isEmpty == true)
    let toolsOnly = try SyncBatch.combined([onlyTools], now: now, weekly: nil)
    assert(toolsOnly.tools.count == 1 && toolsOnly.tools.first?.kind == .search)
    assert(!toolsOnly.windows(1)[4].available && toolsOnly.windows(1)[4].total == 0)
    let empty = try SyncBatch(Snapshot(date: now), device: peer, scope: owner, includeHermes: false)
    let update = onlyTools.sending(ifNewTo: empty.cacheVersion)
    assert(update.bytes == nil && update.actions != nil)
    let recovered = try update.restored(from: empty, now: now)
    assert(recovered.actions == onlyTools.actions)

    // Filtering the middle record cannot shift the speed of the next event.
    var skipped = event, direct = event
    skipped.owner = "other"
    skipped.speed = .standard
    direct.identity = digest("direct-usage")
    direct.hermes = true
    direct.owner = nil
    direct.speed = .fast
    let source = Snapshot(events: [event, skipped, direct], date: now)
    let optedIn = try SyncBatch(source, device: peer, scope: owner, includeHermes: true)
    let optedOut = try SyncBatch(source, device: peer, scope: owner, includeHermes: false)
    let sent = try optedIn.events()
    assert(sent.map(\.speed) == [.unknown, .fast] && sent.last?.hermes == true)
    assert(optedOut.speeds == nil && optedOut.bytes == original.bytes)

    // Unrecognized tier bytes, truncated or malformed tool metadata, future
    // completion timestamps and invalid digest characters cannot enter a cache.
    for invalid in [Data(), Data([255]), Data([1,2])] {
        var broken = fast
        broken.speeds = invalid
        assert((try? broken.restored(from: nil, now: now)) == nil)
    }
    for offset in [0, 32, 40, 81] {
        var broken = fast
        broken.actions![offset] = offset == 32 ? 0x7f : 0xff
        assert((try? broken.restored(from: nil, now: now)) == nil)
    }
    var truncated = fast
    truncated.actions?.removeLast()
    assert((try? truncated.restored(from: nil, now: now)) == nil)
    print("PASS • tier reconciliation, tool identity, scoped transfer, legacy peers and cache invalidation")
}
