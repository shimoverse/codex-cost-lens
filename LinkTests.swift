import Foundation
import Network

// Run the production protocol between two isolated stores on this machine.
// Do not publish a service, browse the LAN or use the actual sign-in.
@MainActor func testLinks(_ directory: URL) async throws {
    func listen(_ host: LocalSync) async throws -> (NWListener, NWEndpoint) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            Task { @MainActor in host.accept(connection) }
        }
        listener.start(queue: .main)
        for _ in 0..<200 {
            if let port = listener.port, port.rawValue != 0 {
                return (listener, .hostPort(host: .ipv4(.loopback), port: port))
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        listener.cancel()
        throw SyncFailure.offline
    }
    func rejected(_ expected: SyncFailure? = nil, _ attempt: () async throws -> Void) async {
        do {
            try await attempt()
            assertionFailure("Unexpectedly accepted an unauthorized connection")
        } catch {
            if let expected { assert(error as? SyncFailure == expected, "Unexpected failure \(error)") }
        }
    }

    let primary = SyncStore(folder: directory.appendingPathComponent("host"))
    let other = SyncStore(folder: directory.appendingPathComponent("client"))
    let scope = syncScope("test-user", "test-workspace")!
    let plan = Plan(day: 18, price: 20)!
    let stamp = Date().addingTimeInterval(-5)
    func event(_ key: String) -> Event {
        let counts = Counts(input_tokens: 100_000, cached_input_tokens: 0, cache_write_input_tokens: 0,
                            output_tokens: 10_000, total_tokens: 110_000)
        return Event(date: stamp, model: "gpt-6.2-sol", counts: counts, cumulative: 110_000,
                     identity: digest(key), owner: scope, effort: .medium, reasoningTokens: 1200)
    }
    let privateChat = ChatLabel(id: "thread", projectID: "one", projectName: "Local project", title: "Local chat")
    let first = Snapshot(events: [event("shared"), event("first")],
                         chatLabels: [event("shared").billingKey: privateChat, event("first").billingKey: privateChat])
    let report = OpenClawDay(date: Calendar.billing.startOfDay(for: stamp), tokens: 25074, cost: 0.0051)
    let second = Snapshot(events: [event("shared"), event("second")], openClaw: [report])
    func check(_ mac: LocalSync, requests: Int, others: Int = 1, reports: [OpenClawDay] = []) async throws {
        guard let state = mac.state else { throw SyncFailure.storage }
        assert(state.sources.count == others && state.secrets.count == (state.hosting ? others : 1))
        // Use the view the menu actually renders. The scan and merge are asynchronous.
        for _ in 0..<200 {
            if let combined = mac.combined, combined.events.count == requests, combined.openClaw == reports {
                let period = combined.windows(plan.day, calendar: state.calendar)[4]
                assert(period.requests == requests && abs(period.total - 0.30 * Double(requests)) < 0.000001)
                assert(period.efforts[.medium]?.reasoningTokens == Double(requests * 1200))
                if state.hosting {
                    precondition(period.work.requests == 2 && period.work.chats.first?.name == privateChat.title)
                } else {
                    precondition(period.work.chats.isEmpty && combined.chatLabels.isEmpty)
                }
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw SyncFailure.invalid
    }

    let host = LocalSync(store: primary, discovery: false)
    let client = LocalSync(store: other, discovery: false)
    host.update(scope: scope, snapshot: first, plan: plan)
    client.update(scope: scope, snapshot: second, plan: nil)
    let (listener, endpoint) = try await listen(host)
    defer { listener.cancel() }
    host.showCode()
    let incorrect = host.code == "000000" ? "000001" : "000000"
    await rejected(.wrongCode) { try await client.exchange(endpoint, host: host.id, code: incorrect) }
    assert(host.state == nil && client.state == nil)

    client.update(scope: syncScope("another-user", "test-workspace"), snapshot: second, plan: nil)
    host.showCode()
    await rejected(.differentAccount) { try await client.exchange(endpoint, host: host.id, code: host.code) }
    assert(host.state == nil && client.state == nil)

    client.update(scope: scope, snapshot: second, plan: nil)
    host.showCode()
    guard let code = host.code, code.count == 6, code.allSatisfy(\.isNumber) else { throw SyncFailure.invalid }
    try await client.exchange(endpoint, host: host.id, code: code)
    assert(host.code == nil && client.state?.primary == host.id && client.state?.plan == plan)
    try await check(host, requests: 3)
    try await check(client, requests: 3, reports: [report])
    client.includeOpenClaw(true)
    let hostFile = primary.folder.appendingPathComponent("devices-v1.plist")
    var savedMtime: Date?
    for pass in 0..<2 {
        try await client.exchange(endpoint, host: host.id, code: nil)
        try await check(host, requests: 3, reports: [report])
        try await check(client, requests: 3, reports: [report])
        let mtime = try hostFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if pass == 0 {
            savedMtime = mtime
            try await Task.sleep(nanoseconds: 5_000_000)
        } else {
            assert(mtime == savedMtime, "Unchanged sync poll unexpectedly rewrote devices-v1.plist")
        }
    }
    listener.cancel()

    // Both apps restart. New work done while disconnected catches up without another code.
    let resumed = LocalSync(store: primary, discovery: false)
    let rejoined = LocalSync(store: other, discovery: false)
    assert(resumed.id == host.id && rejoined.id == client.id)
    assert(rejoined.state?.includeOpenClaw == true)
    rejoined.includeOpenClaw(false) // Even without a verified account, revocation must persist.
    let revoked = try other.load()
    assert(revoked?.includeOpenClaw == false)
    rejoined.includeOpenClaw(true)
    assert(rejoined.state?.includeOpenClaw == false)
    let more = Snapshot(events: second.events + [event("offline")], openClaw: [report])
    resumed.update(scope: scope, snapshot: first, plan: plan)
    rejoined.update(scope: scope, snapshot: more, plan: nil)
    try await check(resumed, requests: 3, reports: [report])
    let (nextListener, next) = try await listen(resumed)
    defer { nextListener.cancel() }
    for _ in 0..<2 {
        try await rejoined.exchange(next, host: resumed.id, code: nil)
        try await check(resumed, requests: 4)
        try await check(rejoined, requests: 4, reports: [report])
    }
    rejoined.update(scope: syncScope("test-user", "other-workspace"), snapshot: more, plan: nil)
    assert(rejoined.paused && rejoined.combined == nil)
    await rejected(.offline) { try await rejoined.exchange(next, host: resumed.id, code: nil) }
    rejoined.update(scope: scope, snapshot: more, plan: nil)
    try await rejoined.exchange(next, host: resumed.id, code: nil)
    try await check(rejoined, requests: 4, reports: [report])
    // A third Mac gets both existing origins, but cannot forward their records as its own.
    let third = LocalSync(store:SyncStore(folder:directory.appendingPathComponent("third")), discovery:false)
    third.update(scope:scope,snapshot:Snapshot(events:[event("third"), event("shared")]),plan:nil)
    resumed.showCode()
    try await third.exchange(next, host:resumed.id, code:resumed.code)
    try await check(third,requests:5,others:2)
    try await check(resumed,requests:5,others:2)
    try await rejoined.exchange(next,host:resumed.id,code:nil)
    try await check(rejoined,requests:5,others:2,reports:[report])
    resumed.forget(third.id)
    try await rejoined.exchange(next,host:resumed.id,code:nil)
    try await check(rejoined,requests:4,reports:[report])
    await rejected { try await third.exchange(next,host:resumed.id,code:nil) }

    // Canceled and consumed codes cannot enroll a fresh Mac.
    let extra = LocalSync(store:SyncStore(folder:directory.appendingPathComponent("extra")), discovery:false)
    extra.update(scope:scope,snapshot:second,plan:nil)
    await rejected { try await extra.exchange(next,host:resumed.id,code:code) }
    resumed.showCode()
    let canceled = resumed.code!
    resumed.cancel()
    await rejected { try await extra.exchange(next,host:resumed.id,code:canceled) }
    assert(extra.state == nil)
    let priorID = resumed.id
    resumed.forget(rejoined.id)
    await rejected { try await rejoined.exchange(next, host: priorID, code: nil) }
    let removed = try primary.load()
    assert(removed == nil)
    print("PASS • three-Mac local pairing, cancellation, account mismatch, restart, offline catch-up, duplicate requests and revocation")
}
