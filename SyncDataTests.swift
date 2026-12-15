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
