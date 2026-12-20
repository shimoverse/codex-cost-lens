import AppKit
import Combine
import Foundation

// The presence of the binding locks this installation to Google mode. Authentication
// is separate, so a missing Keychain item can never reactivate old LAN credentials.
struct CloudBinding: Codable, Equatable {
    var owner: String
    var scope: String
    var device: UUID
    var generation: UUID?
    var zone: String
    var plan: Plan?
    var pendingPlan = false
    var includeHermes = false
    var includeOpenClaw: Bool?
    var paused = false
    var signedOut = false
    var deleting = false
    var deleted = false

    func matches(_ uid: String, scope: String) -> Bool {
        owner == digest(uid) && self.scope == scope
    }
}

struct CloudDisk {
    let folder: URL
    static var standard: Self {
        Self(folder: SyncStore.standard.folder.deletingLastPathComponent().appendingPathComponent("Google Sync"))
    }
    var file: URL { folder.appendingPathComponent("binding-v1.plist") }
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }
    func read() throws -> CloudBinding {
        let data = try Data(contentsOf: file)
        let b = try PropertyListDecoder().decode(CloudBinding.self, from: data)
        guard b.owner.count == 64, b.scope.count == 64, TimeZone(identifier: b.zone) != nil,
              b.plan == nil || b.plan.flatMap({ Plan(day: $0.day, price: $0.price) }) == b.plan
        else { throw SyncFailure.storage }
        return b
    }
    private func prepareFolder() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let flags = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard flags.isDirectory == true, flags.isSymbolicLink != true else { throw SyncFailure.storage }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }
    func save(_ value: CloudBinding) throws {
        try prepareFolder()
        try PropertyListEncoder().encode(value).write(to: file, options: .atomic)
    }

    // A write may succeed even when its response or the following Keychain
    // save fails. Reserve a device before uploading, without locking LAN mode.
    private func pendingFile(_ key: String) -> URL {
        folder.appendingPathComponent("pending-v1-" + key)
    }
    fileprivate func pendingDevice(_ key: String, replacing old: UUID?) throws -> UUID {
        try prepareFolder()
        let url = pendingFile(key)
        if FileManager.default.fileExists(atPath: url.path) {
            guard let device = UUID(uuidString: try String(contentsOf: url, encoding: .utf8))
            else { throw SyncFailure.storage }
            if device != old { return device }
        }
        let device = UUID()
        try Data(device.uuidString.utf8).write(to: url, options: .atomic)
        return device
    }
    fileprivate func clearPending(_ key: String) {
        try? FileManager.default.removeItem(at: pendingFile(key))
    }
}

@MainActor protocol CloudLogin: AnyObject {
    var projectID: String? { get }
    func signIn(window: NSWindow) async throws -> CloudAuth.Session
    func restore() throws -> CloudAuth.Session?
    func refreshed(_ session: CloudAuth.Session) async throws -> CloudAuth.Session
    func save(_ session: CloudAuth.Session) throws
    func cancel()
    func signOut() throws
}
extension CloudAuth: CloudLogin {}

protocol CloudBackend: AnyObject {
    func sync(token: String, local: Snapshot, plan: Plan?, zone: String, editPlan: Bool,
              includeHermes: Bool, includeOpenClaw: Bool, restartAfterDelete: Bool) async throws -> CloudStore.Result
    func delete(token: String) async throws
}
extension CloudStore: CloudBackend {}

@MainActor final class CloudSync: ObservableObject {
    typealias Session = CloudAuth.Session
    typealias Factory = (String, String, CloudBinding) -> CloudBackend
    private let disk: CloudDisk
    private let auth: CloudLogin
    private let analytics: ProductAnalytics
    private let factory: Factory
    private var binding: CloudBinding?
    private var session: Session?
    private var store: CloudBackend?
    private var task: Task<Void, Never>?
    private var ticket = 0
    private var scope: String?
    private var validUntil = Date.distantPast
    private var nextSync = Date.distantPast
    private var remotes: [SyncBatch]?
    private var rendering = 0
    private var local: Snapshot?
    private var lastAttemptedRestore = false
    private var connectionEntry: ProductAnalytics.Entry = .settings
    @Published private var restartKey: String?
    var changed: (() -> Void)?
    var migrated: (() throws -> Void)?
    @Published private(set) var committed = false
    @Published private(set) var busy = false
    @Published private(set) var authorizing = false
    @Published private(set) var email: String?
    @Published private(set) var lastSynced: Date?
    @Published private(set) var devices = 0
    @Published private(set) var notice: String?
    @Published private(set) var combined: Snapshot?
    @Published private(set) var signedIn = false

    var available: Bool {
        #if RENDER
        previewAvailable
        #else
        auth.projectID != nil
        #endif
    }
    var paused: Bool { binding?.paused == true }
    var deleted: Bool { binding?.deleted == true }
    var requiresRestart: Bool { deleted || restartKey != nil }
    var includeHermes: Bool { binding?.includeHermes == true }
    var includeOpenClaw: Bool { binding?.includeOpenClaw == true }
    var matched: Bool { binding != nil && binding?.scope == scope && Date() < validUntil }
    var plan: Plan? { matched && signedIn ? binding?.plan : nil }
    var savedTimeZone: TimeZone? { binding.flatMap { TimeZone(identifier: $0.zone) } }
    var calendar: Calendar? {
        guard matched, signedIn, let zone = binding?.zone, let tz = TimeZone(identifier: zone) else { return nil }
        var cal = Calendar.billing
        cal.timeZone = tz
        return cal
    }

    init(load: Bool = true, disk: CloudDisk = .standard, login: CloudLogin? = nil,
         analytics: ProductAnalytics? = nil,
         factory: @escaping Factory = { project, uid, b in
             CloudStore(projectID: project, uid: uid, scope: b.scope, device: b.device, generation: b.generation)
         }) {
        self.auth = login ?? CloudAuth()
        self.analytics = analytics ?? .shared
        self.disk = disk
        self.factory = factory
        if load && disk.exists {
            committed = true
            do { binding = try disk.read() }
            catch { notice = "Cannot read Google sync settings. Check local storage." }
        }
    }

    #if RENDER
    var previewAvailable = true

    func sample(email: String? = nil, committed: Bool = false, deleted: Bool = false) {
        self.email = email
        self.committed = committed
        self.signedIn = email != nil
        if committed {
            binding = CloudBinding(owner: digest("example"), scope: "example", device: UUID(),
                                   zone: "America/Los_Angeles", signedOut: email == nil, deleted: deleted)
            scope = "example"
            validUntil = .distantFuture
        }
        devices = email == nil ? 0 : 2
        lastSynced = email == nil ? nil : Calendar.billing.date(
            from: DateComponents(year: 2026, month: 12, day: 12, hour: 14, minute: 20))
    }
    #endif

    private func persist(_ value: CloudBinding) throws {
        try disk.save(value)
        objectWillChange.send()
        binding = value
        committed = true
    }

    private func invalidate() {
        ticket += 1
        rendering += 1
        task?.cancel()
        task = nil
        if authorizing { auth.cancel() }
        busy = false
        authorizing = false
        remotes = nil
        combined = nil
        store = nil
        nextSync = .distantPast
        lastSynced = nil
        devices = 0
    }

    private func forgetSession() {
        session = nil
        signedIn = false
        email = nil
    }

    func observe(account: AccountStatus?, local: Snapshot?, force: Bool = false) {
        let active = account.flatMap { $0.fresh(Date()) ? $0 : nil }
        let current = active?.syncID
        if current != scope {
            invalidate()
            if restartKey != nil { restartKey = nil; notice = nil }
            scope = current
            forgetSession()
            lastAttemptedRestore = false
            if binding != nil { notice = current == binding?.scope ? nil : "Sync paused. Check the original Codex account and workspace." }
        }
        self.local = local
        validUntil = active?.checked.addingTimeInterval(300) ?? .distantPast
        guard matched, let b = binding, !b.signedOut, !b.deleted, !busy else { return }
        if !lastAttemptedRestore && session == nil {
            lastAttemptedRestore = true
            do {
                if let stored = try auth.restore(), b.matches(stored.uid, scope: b.scope) {
                    session = stored
                    email = stored.email
                    signedIn = true
                } else { notice = "Sign in again to resume Google sync." }
            } catch { notice = "Unlock your keychain or sign in again." }
        }
        guard signedIn, !paused else { return }
        if !b.deleting { merge() }
        if force || Date() >= nextSync { syncNow(entry: force ? .settings : .background) }
    }

    // A new local scan changes the estimate immediately, without a database write.
    private func merge() {
        guard let local, let remotes, let b = binding, matched, signedIn, !paused else { return }
        rendering += 1
        let serial = rendering
        Task {
            let view = try? await Task.detached(priority: .utility) {
                let own = try SyncBatch(local, device: b.device, scope: b.scope, includeHermes: b.includeHermes)
                return try SyncBatch.combined([own] + remotes, local: local, scope: b.scope, device: b.device)
            }.value
            guard serial == rendering, matched else { return }
            combined = view
            if view == nil { notice = "Couldn’t combine usage. Showing this Mac only." }
            changed?()
        }
    }

    func signIn(window: NSWindow, plan: Plan?, zone: String, owner: String?,
                entry: ProductAnalytics.Entry = .settings, restart: Bool = false,
                verify: @escaping () async -> String?) {
        guard !busy, let project = auth.projectID, let scope, validUntil > Date(), local != nil,
              owner == nil || owner == scope else {
            notice = "Check your Codex sign-in and workspace, then try again."
            return
        }
        guard !committed || (binding != nil && (binding?.scope == scope || deleted)) else {
            notice = "Return to the original Codex account and workspace."
            return
        }
        guard restart == requiresRestart else { return }
        notice = nil
        busy = true
        connectionEntry = entry
        analytics.track(.connection, mode: .google, entry: entry, outcome: .started)
        authorizing = true
        ticket += 1
        let request = ticket
        task = Task {
            var pending: String?
            do {
                let user = try await auth.signIn(window: window)
                guard request == ticket else { return }
                guard await verify() == scope, scope == self.scope, Date() < validUntil else { throw SyncFailure.differentAccount }
                guard request == ticket else { return }
                guard let local else { throw CloudStore.Failure.unavailable }
                let key = digest(project + "\0" + user.uid + "\0" + scope)
                guard restartKey == nil || restartKey == key,
                      restart || binding?.matches(user.uid, scope: scope) != false else {
                    analytics.track(.connection, mode: .google, entry: entry, outcome: .failed, reason: .account)
                    notice = restartKey == nil ? "Use the Google account you originally connected on this Mac."
                                               : "That’s a different Google account. Sign in again to connect it."
                    restartKey = nil
                    finish(request)
                    return
                }
                var b: CloudBinding
                if let binding, !restart {
                    b = binding
                } else {
                    let device = try disk.pendingDevice(key, replacing: binding?.device)
                    pending = key
                    b = CloudBinding(owner: digest(user.uid), scope: scope, device: device,
                                     zone: zone, plan: restart ? nil : plan)
                }
                authorizing = false
                b.paused = false
                b.signedOut = false
                let backend = factory(project, user.uid, b)
                try await exchange(user, backend, b, local, request, restart: restart)
                if request == ticket && !b.deleting {
                    if let pending { disk.clearPending(pending) }
                    restartKey = nil
                    analytics.track(.connection, mode: .google, entry: entry, outcome: .success)
                    if devices >= 2 { analytics.track(.paired, mode: .google) }
                }
            } catch {
                if request == ticket {
                    if case CloudStore.Failure.deleted = error, !committed, let pending {
                        // A replacement Mac has no local tombstone. Require a
                        // separate confirmation for this exact Google account.
                        if !restart { disk.clearPending(pending) }
                        restartKey = pending
                    }
                    if case CloudAuth.Failure.cancelled = error {
                        analytics.track(.connection, mode: .google, entry: entry, outcome: .cancelled)
                    } else {
                        analytics.track(.connection, mode: .google, entry: entry, outcome: .failed, reason: Self.reason(error))
                    }
                    failure(error)
                }
            }
            finish(request)
        }
    }

    func cancelSignIn() {
        guard authorizing else { return }
        analytics.track(.connection, mode: .google, entry: connectionEntry, outcome: .cancelled)
        ticket += 1
        task?.cancel()
        auth.cancel()
        busy = false
        authorizing = false
        notice = "Sign-in canceled. Your setup is unchanged."
    }

    func syncNow(entry: ProductAnalytics.Entry = .settings) {
        guard !busy, signedIn, matched, let b = binding, !b.paused, let local,
              let current = session, let project = auth.projectID else { return }
        busy = true
        ticket += 1
        let request = ticket
        nextSync = Date().addingTimeInterval(300)
        task = Task {
            do {
                let user = try await auth.refreshed(current)
                guard request == ticket, matched, user.uid == current.uid else { throw SyncFailure.differentAccount }
                let backend = store ?? factory(project, user.uid, b)
                try await exchange(user, backend, b, local, request)
                if request == ticket && !b.deleting {
                    analytics.track(.sync, mode: .google, entry: entry, outcome: .success)
                    if devices >= 2 { analytics.track(.paired, mode: .google) }
                }
            } catch {
                if request == ticket {
                    analytics.track(.sync, mode: .google, entry: entry, outcome: .failed, reason: Self.reason(error))
                    failure(error)
                }
            }
            finish(request)
        }
    }

    private func exchange(_ user: Session, _ backend: CloudBackend, _ value: CloudBinding,
                          _ input: Snapshot, _ request: Int, restart: Bool = false) async throws {
        var b = value
        guard request == ticket, scope == b.scope, validUntil > Date(), b.matches(user.uid, scope: b.scope)
        else { throw SyncFailure.differentAccount }
        if b.deleting {
            try await backend.delete(token: user.idToken)
            guard request == ticket else { return }
            try completeDeletion(b)
            return
        }
        let result = try await backend.sync(token: user.idToken, local: input, plan: b.plan, zone: b.zone,
                                            editPlan: b.pendingPlan, includeHermes: b.includeHermes,
                                            includeOpenClaw: b.includeOpenClaw == true, restartAfterDelete: restart)
        guard request == ticket, scope == b.scope, validUntil > Date() else { throw SyncFailure.differentAccount }
        let first = !committed
        if session?.idToken != user.idToken { try auth.save(user) }
        b.generation = result.generation
        b.zone = result.zone
        b.plan = result.plan
        b.pendingPlan = false
        do { try persist(b) } catch {
            if first || restart { try? auth.signOut() }
            throw error
        }
        notice = nil
        if first {
            do { try migrated?() }
            catch { notice = "Google is connected. Some old pairing data could not be removed." }
        }
        store = backend
        session = user
        lastAttemptedRestore = true
        signedIn = true
        email = user.email
        lastSynced = result.checked
        nextSync = Date().addingTimeInterval(900)
        devices = result.devices
        remotes = result.remotes
        combined = result.snapshot
        rendering += 1
        if input.date != local?.date || input.openClaw != local?.openClaw { merge() }
    }

    private func finish(_ request: Int) {
        guard request == ticket else { return }
        authorizing = false
        busy = false
        task = nil
        changed?()
    }

    private static func reason(_ error: Error) -> ProductAnalytics.Reason {
        switch error {
        case CloudAuth.Failure.keychain, SyncFailure.storage: return .storage
        case CloudAuth.Failure.expired: return .expired
        case CloudStore.Failure.authorization, SyncFailure.differentAccount: return .account
        case CloudStore.Failure.conflict: return .conflict
        case CloudStore.Failure.invalid, CloudAuth.Failure.invalidResponse: return .invalid
        case is URLError: return .offline
        default: return .unavailable
        }
    }

    private func failure(_ error: Error) {
        switch error {
        case CloudAuth.Failure.cancelled: notice = "Sign-in canceled. Your setup is unchanged."
        case CloudAuth.Failure.keychain: notice = "Couldn’t access your keychain. Unlock it and try again."
        case CloudAuth.Failure.expired, CloudStore.Failure.authorization:
            invalidate()
            forgetSession()
            notice = "Check access and sign in to Google again."
            changed?()
        case SyncFailure.differentAccount: notice = "Check the original Codex account and workspace."
        case CloudStore.Failure.conflict: notice = "Another Mac just updated. Sync again to refresh."
        case CloudStore.Failure.tooLarge: notice = "This history is too large to sync."
        case CloudStore.Failure.deleted:
            if let b = binding { try? completeDeletion(b) }
            else { notice = "The shared copy was deleted. Sign in again to start a new sync from this Mac." }
        default:
            notice = committed ? "Sync interrupted. Check the connection and try again." : "Couldn’t connect. Your current setup is unchanged."
        }
    }

    func editPlan(_ plan: Plan) {
        guard var b = binding, matched, signedIn, !b.deleting else { return }
        b.plan = plan
        b.pendingPlan = true
        update(b)
    }

    func setHermes(_ enabled: Bool) {
        guard var b = binding, matched, signedIn, !b.deleting else { return }
        b.includeHermes = enabled
        update(b)
    }

    func setOpenClaw(_ enabled: Bool) {
        guard var b = binding, includeOpenClaw != enabled,
              !enabled || (matched && signedIn && !b.deleting) else { return }
        b.includeOpenClaw = enabled
        update(b)
    }

    func pause(_ paused: Bool) {
        guard var b = binding, signedIn, !b.deleting else { return }
        b.paused = paused
        update(b)
        if self.paused == paused { analytics.track(.sync, mode: .google, outcome: paused ? .paused : .resumed) }
    }

    private func update(_ b: CloudBinding) {
        do { try persist(b) }
        catch { notice = "Couldn’t save changes on this Mac."; return }
        invalidate()
        notice = nil
        changed?()
        if !b.paused { syncNow() }
    }

    func signOut() {
        guard var b = binding else { return }
        b.signedOut = true
        b.paused = false
        b.includeHermes = false
        b.includeOpenClaw = false
        b.plan = nil
        b.pendingPlan = false
        do { try persist(b) }
        catch { notice = "Couldn’t save sign-out. Check local storage."; return }
        invalidate()
        forgetSession()
        analytics.track(.sync, mode: .google, outcome: .signedOut)
        do { try auth.signOut(); notice = nil }
        catch { notice = "Sync stopped. Keychain removal failed." }
        changed?()
    }

    func delete() {
        guard var b = binding, signedIn, matched, !busy else { return }
        b.deleting = true
        b.paused = false
        update(b)
    }

    private func completeDeletion(_ value: CloudBinding) throws {
        var b = value
        b.deleting = false
        b.deleted = true
        b.signedOut = true
        b.plan = nil
        b.includeHermes = false
        b.includeOpenClaw = false
        b.pendingPlan = false
        try persist(b)
        invalidate()
        forgetSession()
        analytics.track(.sync, mode: .google, outcome: .deleted)
        do { try auth.signOut(); notice = "Cloud records for this workspace were deleted." }
        catch { notice = "Cloud records were deleted. Couldn’t remove the Keychain entry." }
        changed?()
    }
}
