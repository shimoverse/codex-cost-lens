import AppKit

// Deliberately let suspended operations finish after cancellation. The production
// coordinator must reject late results even when the underlying request succeeds.
@MainActor private final class MigrationFixture: CloudLogin, CloudBackend {
    typealias Session = CloudAuth.Session
    var projectID: String? = "demo-cost-lens"
    var owner = Session(uid: "fixture-uid", email: "owner@example.invalid", idToken: "fixture-bearer")
    let stranger = Session(uid: "foreign-uid", email: "other@example.invalid", idToken: "foreign-bearer")
    var generation = UUID()
    let onlinePlan = Plan(day: 23, price: 30)!
    var useStranger = false
    var stored: Session?
    var logins = 0, restores = 0, writes = 0, deletions = 0
    var holdLogin = false, holdUpload = false, failedDelete = false
    var lostReply = false, failedSave = false
    var uploaded = Set<UUID>()
    var events: [(String, [String: String])] = []
    private lazy var analytics = ProductAnalytics(defaults: nil, configure: { _ in true },
                                                  send: { [weak self] name, data in self?.events.append((name, data)) })
    var failedExchange: CloudStore.Failure?
    var suspended: CheckedContinuation<Void, Never>?
    var resumed = 0
    var lastDevice: UUID?
    var lastGeneration: UUID?
    var lastPlan: Plan?
    var sharingHermes = false, sharingOpenClaw = false, explicitRestart = false

    private func suspend() async {
        await withCheckedContinuation { suspended = $0 }
        resumed += 1
    }
    func release() {
        let waiting = suspended
        suspended = nil
        waiting!.resume()
    }

    func signIn(window: NSWindow) async throws -> Session {
        logins += 1
        if holdLogin { await suspend() }
        return useStranger ? stranger : owner
    }
    func restore() throws -> Session? { restores += 1; return stored }
    func refreshed(_ session: Session) async throws -> Session { session }
    func save(_ session: Session) throws {
        if failedSave { throw CloudAuth.Failure.keychain }
        stored = session
    }
    func cancel() {}
    func signOut() throws { stored = nil }

    func sync(token: String, local: Snapshot, plan: Plan?, zone: String, editPlan: Bool,
              includeHermes: Bool, includeOpenClaw: Bool, restartAfterDelete: Bool) async throws -> CloudStore.Result {
        precondition(token == owner.idToken)
        writes += 1
        lastPlan = plan
        explicitRestart = restartAfterDelete
        sharingHermes = includeHermes
        sharingOpenClaw = includeOpenClaw
        if holdUpload { await suspend() }
        if let failedExchange { throw failedExchange }
        uploaded.insert(lastDevice!)
        if lostReply { throw URLError(.networkConnectionLost) }
        return CloudStore.Result(snapshot: local, remotes: [], plan: editPlan ? plan : onlinePlan,
                                 zone: "Pacific/Auckland", devices: 2, checked: Date(), generation: generation)
    }

    func delete(token: String) async throws {
        precondition(token == owner.idToken)
        deletions += 1
        if failedDelete { throw CloudStore.Failure.unavailable }
    }

    func launch(_ disk: CloudDisk) -> CloudSync {
        analytics.setConsent(true)
        return CloudSync(disk: disk, login: self, analytics: analytics) { project, uid, binding in
            precondition(project == self.projectID && uid == self.owner.uid)
            self.lastDevice = binding.device
            self.lastGeneration = binding.generation
            return self
        }
    }
}

@MainActor func cloudSyncTests() async throws {
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    let disk = CloudDisk(folder: temp.appendingPathComponent("binding"))
    let paired = SyncStore(folder: temp.appendingPathComponent("paired"))
    let user = syncScope("fixture-codex-user", "fixture-workspace")!
    let other = syncScope("fixture-codex-user", "other-workspace")!
    let plan = Plan(day: 18, price: 20)!
    let host = UUID()
    try paired.save(SyncState(id: host, primary: host, owner: user,
                              secrets: [UUID(): Data(repeating: 5, count: 16)], sources: [],
                              plan: plan, zone: "UTC", includeHermes: true, includeOpenClaw: true))
    let local = LocalSync(store: paired, discovery: false)
    let sample = Snapshot(date: Date())
    local.update(scope: user, snapshot: sample, plan: plan)
    let mock = MigrationFixture()
    var sync = mock.launch(disk)
    var retired = 0
    sync.migrated = {
        precondition(disk.exists && mock.stored != nil)
        try local.retire()
        retired += 1
    }
    // A presentation anchor for the fake authenticator. Never shown.
    NSApplication.shared.setActivationPolicy(.prohibited)
    let anchor = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                          styleMask: .borderless, backing: .buffered, defer: true)

    func observe(_ id: String, age: TimeInterval = 0) {
        let account = AccountStatus(checked: Date().addingTimeInterval(-age), weekly: nil,
                                    available: nil, nextExpiry: nil, scope: nil, syncID: id)
        sync.observe(account: account, local: sample)
    }
    func signIn(_ verified: String, pairedOwner: String? = nil, restart: Bool = false) {
        sync.signIn(window: anchor, plan: plan, zone: "UTC", owner: pairedOwner,
                    entry: .upgrade, restart: restart) { verified }
    }
    func until(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        preconditionFailure("Timed out waiting for sync test at line \(line)")
    }
    func finish() async throws { try await until { !sync.busy } }

    observe(user, age: 301)
    signIn(user)
    observe(user)
    signIn(user, pairedOwner: other)
    precondition(mock.logins == 0 && mock.restores == 0 && mock.writes == 0 && !sync.busy)
    signIn(other)
    try await finish()
    precondition(mock.writes == 0 && !sync.committed)

    mock.holdLogin = true
    signIn(user)
    try await until { mock.suspended != nil }
    sync.cancelSignIn()
    mock.release()
    try await until { mock.resumed == 1 }
    mock.holdLogin = false
    precondition(!sync.busy && mock.writes == 0 && !sync.committed)
    precondition(mock.events.last?.1 == ["entry_point": "upgrade", "sync_mode": "google", "outcome": "cancelled"])

    // A scanner may be temporarily unavailable by the time the browser returns.
    signIn(user)
    sync.observe(account: AccountStatus(checked: Date(), weekly: nil, available: nil,
                                        nextExpiry: nil, scope: nil, syncID: user), local: nil)
    try await finish()
    precondition(!sync.committed && mock.writes == 0)
    observe(user)

    mock.failedExchange = .unavailable
    signIn(user)
    try await finish()
    precondition(!sync.committed && !disk.exists && mock.stored == nil && retired == 0)
    precondition(local.active?.includeHermes == true)
    mock.failedExchange = nil
    mock.holdUpload = true
    signIn(user)
    try await until { mock.suspended != nil }
    precondition(retired == 0 && mock.stored == nil)
    observe(other)
    mock.release()
    try await until { mock.resumed == 2 }
    precondition(!sync.committed && !sync.signedIn && sync.combined == nil && !disk.exists)
    mock.holdUpload = false
    observe(user)
    signIn(user, pairedOwner: user)
    try await finish()
    let binding = try disk.read()
    let removed = try paired.load()
    precondition(removed == nil && retired == 1 && local.state == nil)
    local.update(scope: user, snapshot: sample, plan: plan)
    local.showCode()
    precondition(!local.available && !local.pending && !local.joining)
    precondition(sync.committed && sync.signedIn && mock.lastPlan == plan && !mock.sharingHermes)
    precondition(!mock.sharingOpenClaw && !sync.includeOpenClaw && binding.includeOpenClaw == nil)
    precondition(mock.events.suffix(2).map(\.0) == ["cl_connection", "cl_multi_mac"])
    precondition(mock.events.dropLast().last?.1["outcome"] == "success")
    precondition(mock.events.filter { $0.0 == "cl_connection" }.allSatisfy { $0.1["entry_point"] == "upgrade" })
    precondition(sync.devices == 2 && sync.plan == mock.onlinePlan && sync.calendar?.timeZone.identifier == "Pacific/Auckland")
    precondition(binding.matches(mock.owner.uid, scope: user) && binding.generation == mock.generation)
    let saved = try Data(contentsOf: disk.file)
    for marker in [mock.owner.uid, mock.owner.email, mock.owner.idToken, "fixture-workspace"] {
        precondition(saved.range(of: Data(marker.utf8)) == nil)
    }

    sync.setHermes(true)
    try await finish()
    precondition(mock.sharingHermes && !mock.sharingOpenClaw)
    sync.setOpenClaw(true)
    try await finish()
    precondition(mock.sharingHermes && mock.sharingOpenClaw && sync.includeOpenClaw)
    sync.setOpenClaw(false)
    try await finish()
    precondition(mock.sharingHermes && !mock.sharingOpenClaw)
    sync.setOpenClaw(true)
    try await finish()
    precondition(mock.events.suffix(2).map(\.0) == ["cl_sync", "cl_multi_mac"])
    precondition(mock.events.dropLast().last?.1["outcome"] == "success")
    sync.pause(true)
    let beforePause = mock.writes
    sync = mock.launch(disk)
    observe(user)
    sync.syncNow()
    precondition(sync.committed && sync.paused && mock.writes == beforePause && sync.combined == nil)
    precondition(sync.includeOpenClaw)
    sync.setOpenClaw(false)
    let stopped = try disk.read()
    precondition(stopped.includeOpenClaw == false && mock.writes == beforePause)
    sync.setOpenClaw(true)
    sync.pause(false)
    try await finish()
    precondition(mock.writes == beforePause + 1 && mock.lastDevice == binding.device && mock.lastGeneration == binding.generation)
    observe(other)
    precondition(sync.committed && !sync.signedIn && !sync.matched && sync.email == nil && sync.plan == nil && sync.combined == nil)
    observe(user)
    try await finish()
    precondition(sync.signedIn && sync.combined != nil)

    // A detached local merge may be outstanding when the server denies access.
    mock.failedExchange = .authorization
    observe(user)
    sync.syncNow()
    try await finish()
    precondition(sync.committed && !sync.signedIn && sync.combined == nil)
    precondition(sync.lastSynced == nil && sync.devices == 0 && sync.email == nil)
    mock.failedExchange = nil
    signIn(user)
    try await finish()
    precondition(sync.signedIn && sync.combined != nil)

    mock.holdUpload = true
    sync.syncNow()
    try await until { mock.suspended != nil }
    sync.signOut()
    mock.release()
    try await until { mock.resumed == 3 }
    mock.holdUpload = false
    precondition(sync.committed && !sync.signedIn && sync.combined == nil && mock.stored == nil)
    precondition(!sync.includeOpenClaw)
    let oldRestores = mock.restores, oldWrites = mock.writes
    sync = mock.launch(disk)
    observe(user)
    mock.useStranger = true
    signIn(user)
    try await finish()
    precondition(sync.committed && !sync.signedIn && mock.restores == oldRestores && mock.writes == oldWrites)
    mock.useStranger = false
    signIn(user)
    try await finish()
    precondition(sync.signedIn && !mock.sharingHermes && !mock.sharingOpenClaw && !mock.explicitRestart)
    mock.stored = mock.stranger
    sync = mock.launch(disk)
    observe(user)
    precondition(!sync.signedIn && !sync.busy && sync.committed)
    mock.stored = mock.owner
    sync = mock.launch(disk)
    observe(user)
    try await finish()

    sync.setOpenClaw(true)
    try await finish()
    precondition(sync.includeOpenClaw && !mock.sharingHermes)
    mock.failedDelete = true
    sync.delete()
    try await finish()
    let deleting = try disk.read()
    precondition(deleting.deleting && !deleting.deleted && mock.deletions == 1)
    let beforeDelete = mock.writes
    mock.failedDelete = false
    mock.events.removeAll()
    sync = mock.launch(disk)
    observe(user)
    try await finish()
    precondition(mock.deletions == 2 && sync.deleted && sync.committed && !sync.signedIn && mock.stored == nil)
    precondition(!sync.includeOpenClaw)
    precondition(mock.events.map(\.0) == ["cl_sync"] && mock.events.first?.1["outcome"] == "deleted")
    sync = mock.launch(disk)
    observe(user)
    sync.syncNow()
    precondition(sync.deleted && sync.requiresRestart && !sync.busy && mock.writes == beforeDelete)
    signIn(user)
    precondition(!sync.busy && mock.writes == beforeDelete)
    mock.generation = UUID()
    mock.lostReply = true
    signIn(user, restart: true)
    try await finish()
    let newDevice = mock.lastDevice
    precondition(sync.deleted && mock.explicitRestart && newDevice != binding.device && mock.lastGeneration == nil)
    mock.lostReply = false
    sync = mock.launch(disk)
    observe(user)
    signIn(user, restart: true)
    try await finish()
    let restarted = try disk.read()
    precondition(mock.explicitRestart && sync.signedIn && !sync.requiresRestart && restarted.device == newDevice)
    precondition(restarted.generation == mock.generation && restarted.generation != binding.generation)

    // A damaged binding must never unlock LAN pairing.
    try Data("unreadable".utf8).write(to: disk.file)
    sync = mock.launch(disk)
    observe(user)
    precondition(sync.committed && !sync.signedIn && !sync.matched && sync.notice != nil)

    // A remote commit may survive a dropped response or a Keychain failure.
    // Neither event can produce an extra device, even across app launches.
    let retryDisk = CloudDisk(folder: temp.appendingPathComponent("retry"))
    let retry = MigrationFixture()
    retry.lostReply = true
    sync = retry.launch(retryDisk)
    observe(user)
    signIn(user)
    try await finish()
    let reserved = retry.lastDevice!
    precondition(!sync.committed && !retryDisk.exists && retry.uploaded == [reserved])
    let files = try fm.contentsOfDirectory(atPath: retryDisk.folder.path)
    precondition(files.count == 1)
    let pending = retryDisk.folder.appendingPathComponent(files[0])
    let body = try String(contentsOf: pending, encoding: .utf8)
    precondition(body == reserved.uuidString)
    for marker in [retry.projectID!, retry.owner.uid, retry.owner.email, retry.owner.idToken, user] {
        precondition(!files[0].contains(marker))
    }
    // Other projects, Google accounts and workspaces get independent attempts.
    let alternate = MigrationFixture()
    alternate.lostReply = true
    for i in 0..<3 {
        alternate.projectID = i == 0 ? "demo-other-project" : retry.projectID
        alternate.owner = i == 1 ? alternate.stranger : retry.owner
        let id = i == 2 ? other : user
        sync = alternate.launch(retryDisk)
        observe(id)
        signIn(id)
        try await finish()
    }
    precondition(alternate.uploaded.count == 3 && !alternate.uploaded.contains(reserved))
    retry.lostReply = false
    retry.failedSave = true
    sync = retry.launch(retryDisk)
    observe(user)
    signIn(user)
    try await finish()
    precondition(!sync.committed && !retryDisk.exists && retry.stored == nil && retry.uploaded == [reserved])
    // Analytics activation is independent of the failed connection attempt.
    let connectionEvents = retry.events.filter { $0.0 != "cl_app_started" }
    precondition(!connectionEvents.isEmpty && connectionEvents.allSatisfy { $0.0 == "cl_connection" && $0.1["outcome"] != "success" })
    retry.failedSave = false
    sync = retry.launch(retryDisk)
    observe(user)
    signIn(user)
    try await finish()
    let recovered = try retryDisk.read()
    precondition(sync.signedIn && recovered.device == reserved && retry.uploaded == [reserved] && retry.writes == 3)
    precondition(!fm.fileExists(atPath: pending.path))

    // A replacement Mac needs explicit consent to repopulate a deleted group.
    let fresh = MigrationFixture()
    fresh.failedExchange = .deleted
    sync = fresh.launch(CloudDisk(folder: temp.appendingPathComponent("replacement")))
    observe(user)
    signIn(user, restart: true)
    precondition(!sync.busy && fresh.logins == 0)
    signIn(user)
    try await finish()
    let provisional = fresh.lastDevice
    precondition(sync.requiresRestart && !sync.committed && !fresh.explicitRestart)
    fresh.failedExchange = nil
    signIn(user)
    precondition(!sync.busy && fresh.writes == 1)
    fresh.useStranger = true
    signIn(user, restart: true)
    try await finish()
    precondition(!sync.committed && !sync.requiresRestart && fresh.writes == 1)
    fresh.useStranger = false
    fresh.failedExchange = .deleted
    signIn(user)
    try await finish()
    precondition(sync.requiresRestart)
    observe(other)
    signIn(other, restart: true)
    precondition(!sync.busy && !sync.requiresRestart && fresh.writes == 2)
    observe(user)
    signIn(user)
    try await finish()
    fresh.failedExchange = nil
    signIn(user, restart: true)
    try await finish()
    precondition(sync.signedIn && sync.committed && !sync.requiresRestart && fresh.explicitRestart)
    precondition(fresh.lastDevice != provisional && fresh.lastGeneration == nil && fresh.lastPlan == nil)
    print("PASS • stable first upload across lost replies, failed credential saves, isolated attempts and confirmed restarts")
    print("PASS • one-way Google migration, cancellation, workspace and login changes, delayed writes, pause, deletion and restart")
}
