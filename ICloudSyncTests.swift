import Foundation

@MainActor func testICloudSync(_ directory: URL) async throws {
    // This is an ordinary temporary directory. Never acquire the user's container.
    let root = directory.standardizedFileURL.appendingPathComponent("drive-\(UUID())", isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let suites = (0..<4).map { _ in "CostLens.ICloudTests.\(UUID())" }
    defer {
        try? fm.removeItem(at: root)
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }
    let prefs = suites.map { UserDefaults(suiteName: $0)! }
    let apple = digest("sample-apple")
    let scope = syncScope("user", "workspace")!
    let other = syncScope("user", "another-workspace")!
    let drive = ICloudAccess(entitled: true, identity: { apple }, container: { root })
    let noProfile = ICloudAccess(entitled: false, identity: { apple }, container: { fatalError() })
    let noAccount = ICloudAccess(entitled: true, identity: { nil }, container: { fatalError() })
    let account = AccountStatus(checked: Date(), weekly: nil, available: nil, nextExpiry: nil, scope: nil, syncID: scope)
    let wrong = AccountStatus(checked: Date(), weekly: nil, available: nil, nextExpiry: nil, scope: nil, syncID: other)
    func scan(_ ids: [String]) -> Snapshot {
        let counts = Counts(input_tokens: 100, cached_input_tokens: 10, cache_write_input_tokens: nil,
                            output_tokens: 20, total_tokens: 120)
        var result = Snapshot(date: Date())
        for id in ids {
            result.events.append(Event(date: Date().addingTimeInterval(-60), model: "gpt-6.2-sol",
                                       counts: counts, cumulative: 0, identity: digest(id),
                                       hermes: id == "agent", owner: id == "foreign" ? other : scope))
        }
        return result
    }
    func settle(_ sync: ICloudSync) async throws {
        for _ in 0..<1000 {
            if !sync.busy { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        fatalError("Timed out in synthetic iCloud exchange")
    }
    let d = prefs[0]
    precondition(!ICloudSync(load: true, existing: false, defaults: d, access: noProfile).enabled)
    precondition(!ICloudSync(load: true, existing: false, defaults: d, access: noAccount).enabled)
    precondition(!ICloudSync(load: false, existing: false, defaults: d, access: drive).enabled)
    precondition(!ICloudSync(load: true, existing: true, defaults: d, access: drive).enabled)
    d.set(true, forKey: "seenSetup")
    precondition(!ICloudSync(load: true, existing: false, defaults: d, access: drive).enabled)
    d.removeObject(forKey: "seenSetup")
    d.set(false, forKey: "online")
    precondition(!ICloudSync(load: true, existing: false, defaults: d, access: drive).enabled)

    let first = ICloudSync(load: true, existing: false, defaults: prefs[1], access: drive)
    let second = ICloudSync(load: true, existing: false, defaults: prefs[2], access: drive)
    precondition(first.enabled && second.enabled)
    let a = scan(["one", "duplicate", "foreign", "agent"]), b = scan(["duplicate", "two"])
    first.observe(account: nil, local: a)
    precondition(!first.busy && first.result == nil)
    first.observe(account: account, local: a)
    try await settle(first)
    precondition(first.result?.count == 1, first.status)
    let plan = Plan(day: 31, price: 20)!
    first.edit(plan, scope: scope, zone: "America/Los_Angeles")
    first.observe(account: account, local: a)
    try await settle(first)
    second.observe(account: account, local: b)
    try await settle(second)
    precondition(second.result?.count == 2 && second.result?.snapshot.events.count == 3, second.status)
    precondition(second.plan == plan && second.calendar?.timeZone.identifier == "America/Los_Angeles")
    precondition(second.result?.snapshot.events.allSatisfy { !$0.hermes } == true)
    let reinstalled = ICloudSync(load: true, existing: true, defaults: prefs[1], access: drive)
    reinstalled.observe(account: account, local: a)
    try await settle(reinstalled)
    precondition(reinstalled.result?.count == 2 && reinstalled.result?.snapshot.events.count == 4)
    let next = Plan(day: 1, price: 30)!
    second.edit(next, scope: scope, zone: "UTC")
    second.observe(account: account, local: b)
    try await settle(second)
    reinstalled.observe(account: account, local: a, force: true)
    try await settle(reinstalled)
    precondition(reinstalled.plan == next)
    let unavailable = ICloudAccess(entitled: true, identity: { apple }, container: { nil })
    let offline = ICloudSync(load: true, existing: true, defaults: prefs[1], access: unavailable)
    offline.observe(account: account, local: a)
    try await settle(offline)
    precondition(offline.result == nil && offline.plan == next)
    offline.observe(account: nil, local: a)
    precondition(offline.plan == nil && offline.calendar == nil)
    let stale = AccountStatus(checked: Date().addingTimeInterval(-360), weekly: nil, available: nil,
                              nextExpiry: nil, scope: nil, syncID: scope)
    offline.observe(account: stale, local: a)
    precondition(!offline.matches(scope) && !offline.busy)
    reinstalled.observe(account: wrong, local: a)
    precondition(reinstalled.result == nil && reinstalled.plan == nil && !reinstalled.busy)
    let stranger = ICloudSync(load: true, existing: false, defaults: prefs[3], access: drive)
    stranger.observe(account: wrong, local: a)
    try await settle(stranger)
    precondition(stranger.result?.count == 1 && stranger.result?.snapshot.events.count == 1 && stranger.plan == nil)
    let swapped = ICloudAccess(entitled: true, identity: { digest("other-apple") }, container: { fatalError() })
    let login = ICloudSync(load: true, existing: true, defaults: prefs[1], access: swapped)
    login.observe(account: account, local: a)
    precondition(login.result == nil && !login.busy)
    let folder = root.appendingPathComponent("Library/CostLens-v1/\(scope)")
    let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    precondition(files.filter { $0.pathExtension == "lens" }.count == 2)
    let malformed = folder.appendingPathComponent(UUID().uuidString + ".lens")
    try Data("broken".utf8).write(to: malformed)
    second.observe(account: account, local: b, force: true)
    try await settle(second)
    precondition(second.result?.waiting == true && second.result?.count == 2)
    let isolated = try fm.contentsOfDirectory(at: root.appendingPathComponent("Library/CostLens-v1/\(other)"),
                                              includingPropertiesForKeys: nil).first!
    try fm.copyItem(at: isolated, to: folder.appendingPathComponent(isolated.lastPathComponent))
    second.observe(account: account, local: b, force: true)
    try await settle(second)
    precondition(second.result?.snapshot.events.count == 3)
    second.stop()
    precondition(!ICloudSync(load: true, existing: false, defaults: prefs[2], access: drive).enabled)
    second.start(seed: plan, account: account)
    second.observe(account: account, local: b)
    try await settle(second)
    precondition(second.plan == next)
    second.stop()

    // Change owners while the container lookup is suspended. A cancelled worker
    // must never publish a stale file or install its result on the main actor.
    let gate = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0)
    let held = ICloudAccess(entitled: true, identity: { apple }, container: {
        started.signal()
        _ = gate.wait(timeout: .now() + 10)
        return root
    })
    let delayed = ICloudSync(load: true, existing: false, defaults: d, access: held)
    delayed.start()
    delayed.observe(account: account, local: a)
    let entered = await Task.detached {
        func waitForStart() -> Bool { started.wait(timeout: .now() + 5) == .success }
        return waitForStart()
    }.value
    precondition(entered)
    delayed.observe(account: wrong, local: b)
    gate.signal()
    try await Task.sleep(nanoseconds: 100_000_000)
    let finalFiles = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    precondition(finalFiles.count == files.count + 2 && delayed.result == nil)
    print("PASS • automatic Mac discovery, shared plans, offline merge, duplicate suppression, owner isolation and cancelled writes")
}
