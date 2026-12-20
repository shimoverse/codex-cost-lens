import Foundation
import Security
import Combine

// The iCloud Drive container belongs to this app. Nothing is written into a
// user-visible Documents folder, and nobody needs to select a folder in Finder.
struct ICloudAccess {
    static let identifier = "iCloud.local.costlens.CodexMeter"
    var entitled: Bool
    var identity: () -> String?
    var container: () -> URL?

    static func system() -> Self {
        let key = "com.apple.developer.ubiquity-container-identifiers" as CFString
        let ids = SecTaskCreateFromSelf(nil).flatMap { SecTaskCopyValueForEntitlement($0, key, nil) as? [String] }
        return Self(entitled: ids?.contains(identifier) == true, identity: {
            guard let token = FileManager.default.ubiquityIdentityToken,
                  let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false)
            else { return nil }
            // This is a local account-change sentinel. It never goes into a shared file.
            return digest(data.base64EncodedString())
        }, container: {
            FileManager.default.url(forUbiquityContainerIdentifier: identifier)
        })
    }
}

struct ICloudPlan: Codable, Equatable {
    let value: Plan
    let zone: String
    let edited: Date
    let origin: UUID

    func valid(at now: Date) -> Bool {
        Plan(day: value.day, price: value.price) == value && TimeZone(identifier: zone) != nil &&
            edited.timeIntervalSince1970.isFinite && edited <= now.addingTimeInterval(300)
    }

    static func earlier(_ a: Self, _ b: Self) -> Bool {
        a.edited == b.edited ? a.origin.uuidString < b.origin.uuidString : a.edited < b.edited
    }
}

struct ICloudRecord: Codable {
    let scope: String
    let plan: ICloudPlan?
    let batch: SyncBatch

    func checked(scope: String, device: UUID, now: Date) throws -> Self {
        guard self.scope == scope, batch.device == device, batch.openClaw == nil,
              plan?.valid(at: now) != false else { throw SyncFailure.invalid }
        let restored = try batch.restored(from: nil, now: now)
        guard restored.details == batch.details,
              try !restored.events().contains(where: { $0.hermes }) else { throw SyncFailure.invalid }
        return Self(scope: scope, plan: plan, batch: restored)
    }
}

struct ICloudResult {
    let snapshot: Snapshot
    let plan: ICloudPlan?
    let count: Int
    let waiting: Bool
}

// Only this installation writes its own file. Merge independent device snapshots
// rather than letting two Macs overwrite the same totals while offline.
actor ICloudDrive {
    let access: ICloudAccess
    init(_ access: ICloudAccess) { self.access = access }

    private func coordinate<T>(_ url: URL, writing: Bool, _ action: (URL) throws -> T) throws -> T {
        var error: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator()
        if writing {
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error) { target in
                result = Result { try action(target) }
            }
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error) { target in
                result = Result { try action(target) }
            }
        }
        if let error { throw error }
        guard let result else { throw SyncFailure.storage }
        return try result.get()
    }

    private func verify(_ apple: String) throws {
        try Task.checkCancellation()
        guard access.entitled, access.identity() == apple else { throw SyncFailure.differentAccount }
    }

    private func directory(apple: String, scope: String) throws -> URL {
        try verify(apple)
        guard scope.utf8.count == 64, scope.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let root = access.container(), root.isFileURL else { throw SyncFailure.offline }
        try verify(apple)
        var current = root
        for component in ["Library", "CostLens-v1", scope] {
            current = current.appendingPathComponent(component, isDirectory: true)
            try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let kind = try current.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard kind.isDirectory == true, kind.isSymbolicLink == false else { throw SyncFailure.storage }
        }
        return current
    }

    private func read(_ url: URL, device: UUID, apple: String, scope: String, now: Date) throws -> ICloudRecord? {
        let flags = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
                                                     .isSymbolicLinkKey, .ubiquitousItemHasUnresolvedConflictsKey])
        guard flags.isSymbolicLink == false, flags.ubiquitousItemHasUnresolvedConflicts != true
        else { throw SyncFailure.invalid }
        if flags.isUbiquitousItem == true && flags.ubiquitousItemDownloadingStatus != .current {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            return nil
        }
        return try coordinate(url, writing: false) { target in
            try verify(apple)
            let kind = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard target == url, kind.isRegularFile == true, kind.isSymbolicLink == false,
                  let size = kind.fileSize, size <= SyncBatch.limit + 65536 else { throw SyncFailure.invalid }
            let data = try Data(contentsOf: target)
            guard data.count == size else { throw SyncFailure.invalid }
            return try PropertyListDecoder().decode(ICloudRecord.self, from: data)
                .checked(scope: scope, device: device, now: now)
        }
    }

    func exchange(apple: String, scope: String, device: UUID, local: Snapshot,
                  plan: ICloudPlan?, checked: Date) throws -> ICloudResult {
        let directory = try directory(apple: apple, scope: scope)
        let now = Date()
        let own = directory.appendingPathComponent(device.uuidString + ".lens")
        let mine = try SyncBatch(local, device: device, scope: scope, includeHermes: false)
        let contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var records = [ICloudRecord]()
        var previous: ICloudRecord?
        var waiting = false
        for url in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try verify(apple)
            // A Mac that optimizes storage may initially have only a placeholder.
            let name = url.lastPathComponent
            let placeholder = name.hasPrefix(".") && name.hasSuffix(".lens.icloud")
            let filename = placeholder ? String(name.dropFirst().dropLast(7)) : name
            guard let id = UUID(uuidString: String(filename.prefix(36))), filename == id.uuidString + ".lens" else { continue }
            let file = directory.appendingPathComponent(filename)
            if placeholder {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                if id == device { throw SyncFailure.offline }
                waiting = true
                continue
            }
            do {
                guard let record = try read(file, device: id, apple: apple, scope: scope, now: now) else {
                    if id == device { throw SyncFailure.offline }
                    waiting = true
                    continue
                }
                if id == device { previous = record }
                else if record.batch.captured > now.addingTimeInterval(-135 * 86400) {
                    guard records.count < 5 else { throw SyncFailure.oversized }
                    records.append(record)
                }
            } catch {
                if id == device || records.count >= 5 { throw error }
                waiting = true
            }
        }
        let latest = (records.compactMap(\.plan) + [previous?.plan, plan].compactMap { $0 }).max(by: ICloudPlan.earlier)
        guard latest?.valid(at: now) != false else { throw SyncFailure.invalid }
        let outgoing = ICloudRecord(scope: scope, plan: latest, batch: mine)
        let changed = previous?.batch.cacheVersion != mine.cacheVersion || previous?.batch.partial != mine.partial ||
            previous?.plan != latest || now.timeIntervalSince(previous?.batch.captured ?? .distantPast) > 86400
        // Avoid publishing an empty replacement if a local scan failed.
        if changed && !(mine.bytes?.isEmpty == true && local.issues > 0 && previous != nil) {
            let data = try PropertyListEncoder().encode(outgoing)
            try coordinate(own, writing: true) { target in
                try verify(apple)
                guard target == own, Date().timeIntervalSince(checked) < 300,
                      (try? target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
                else { throw SyncFailure.invalid }
                try data.write(to: target, options: .atomic)
            }
        }
        try verify(apple)
        var combined = try SyncBatch.combined([mine] + records.map(\.batch), local: local, scope: scope, device: device)
        // Local integrations never enter another Mac's snapshot.
        combined.events += local.events.filter { $0.hermes && ($0.owner == nil || $0.owner == scope) }
        return ICloudResult(snapshot: combined, plan: latest, count: records.count + 1, waiting: waiting)
    }
}

// Binding is local. Each install pins its first verified owner pair. A sign-out,
// workspace switch or permission change invalidates the in-flight result.
@MainActor final class ICloudSync {
    private struct Binding: Codable {
        let apple: String
        var scope: String?
        var plan: ICloudPlan?
    }
    private static let setting = "iCloudDrive.enabled.v1"
    private static let owner = "iCloudDrive.owner.v1"
    private static let install = "iCloudDrive.device.v1"
    private let defaults: UserDefaults
    private let access: ICloudAccess
    private let drive: ICloudDrive
    private let device: UUID
    private var binding: Binding?
    private var ticket = 0
    private var job: Task<Void, Never>?
    private var identityObserver: AnyCancellable?
    private var lastScan: Date?
    private var lastRun = Date.distantPast
    private var verifiedScope: String?
    private(set) var result: ICloudResult?
    private(set) var status = "Waiting for a verified Codex account."
    var changed: (() -> Void)?
    #if RENDER
    func showSample(owner: String) {
        binding = Binding(apple: "preview", scope: owner)
        verifiedScope = owner
        status = "Showing usage from 2 Macs."
    }
    #endif
    var enabled: Bool { binding != nil }
    var available: Bool { access.entitled && access.identity() != nil }
    var supported: Bool { access.entitled }
    var busy: Bool { job != nil }
    func matches(_ scope: String?) -> Bool {
        guard let scope, let binding else { return false }
        #if RENDER
        return scope == verifiedScope && scope == binding.scope
        #else
        return scope == verifiedScope && scope == binding.scope && binding.apple == access.identity()
        #endif
    }
    var plan: Plan? { matches(verifiedScope) ? binding?.plan?.value : nil }
    var calendar: Calendar? {
        guard matches(verifiedScope), let zone = binding?.plan?.zone,
              let timeZone = TimeZone(identifier: zone) else { return nil }
        var cal = Calendar.billing
        cal.timeZone = timeZone
        return cal
    }

    init(load: Bool, existing: Bool, defaults: UserDefaults = .standard, access: ICloudAccess = .system()) {
        self.defaults = defaults
        self.access = access
        drive = ICloudDrive(access)
        device = defaults.string(forKey: Self.install).flatMap(UUID.init(uuidString:)) ?? UUID()
        guard supported else { return }
        identityObserver = NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self else { return }
                if self.enabled { self.invalidate("Checking your Apple Account…") }
                self.changed?()
            }
        guard load else { return }
        if defaults.bool(forKey: Self.setting), let data = defaults.data(forKey: Self.owner) {
            binding = try? PropertyListDecoder().decode(Binding.self, from: data)
        } else if !existing && defaults.object(forKey: Self.setting) == nil &&
                    defaults.object(forKey: "online") == nil && !defaults.bool(forKey: "seenSetup") {
            start()
        }
    }

    private func save(_ value: Binding) {
        guard let data = try? PropertyListEncoder().encode(value) else { return }
        defaults.set(device.uuidString, forKey: Self.install)
        defaults.set(data, forKey: Self.owner)
        defaults.set(true, forKey: Self.setting)
        binding = value
    }

    func start(seed: Plan? = nil, account: AccountStatus? = nil) {
        guard supported, !enabled, let apple = access.identity() else { return }
        var b = Binding(apple: apple)
        if let seed, let account, account.fresh(Date()), let scope = account.syncID {
            b.scope = scope
            // An existing shared plan takes precedence over a local setup.
            b.plan = ICloudPlan(value: seed, zone: Calendar.billing.timeZone.identifier,
                                edited: Date(timeIntervalSince1970: 0), origin: device)
        }
        save(b)
        status = "Waiting for a verified Codex account."
    }

    func stop() {
        defaults.set(false, forKey: Self.setting)
        defaults.removeObject(forKey: Self.owner)
        binding = nil
        invalidate("iCloud sync is off.")
    }

    private func invalidate(_ message: String) {
        ticket += 1
        job?.cancel()
        job = nil
        lastScan = nil
        verifiedScope = nil
        lastRun = .distantPast
        result = nil
        status = message
    }

    func edit(_ value: Plan, scope: String?, zone: String) {
        guard var b = binding, matches(scope) else { return }
        b.plan = ICloudPlan(value: value, zone: zone, edited: Date(), origin: device)
        save(b)
        invalidate("Updating your plan…")
        verifiedScope = scope
    }

    func observe(account: AccountStatus?, local: Snapshot?, force: Bool = false) {
        guard var b = binding else { return }
        guard access.identity() == b.apple else {
            invalidate("Sync paused. Check iCloud Drive and your original Apple Account.")
            return
        }
        guard let account, account.fresh(Date()), let scope = account.syncID,
              b.scope == nil || b.scope == scope else {
            invalidate("Sync paused. Check weekly limits and the original ChatGPT account and workspace.")
            return
        }
        if b.scope == nil {
            b.scope = scope
            save(b)
        }
        verifiedScope = scope
        guard let local, !busy, force || lastScan != local.date || Date().timeIntervalSince(lastRun) >= 60 else { return }
        let request = ticket
        status = "Checking iCloud Drive…"
        job = Task { [weak self, drive, device] in
            let outcome: Result<ICloudResult, Error>
            do {
                let value = try await drive.exchange(apple: b.apple, scope: scope, device: device,
                                                     local: local, plan: b.plan, checked: account.checked)
                outcome = .success(value)
            } catch { outcome = .failure(error) }
            guard let self, request == self.ticket, !Task.isCancelled else { return }
            defer { self.changed?() }
            self.job = nil
            guard self.access.identity() == b.apple, self.binding?.scope == scope, account.fresh(Date()) else {
                self.invalidate("Sync paused. Check your accounts.")
                return
            }
            self.lastRun = Date()
            self.lastScan = local.date
            switch outcome {
            case .success(let value):
                self.result = value
                if value.plan != b.plan {
                    b.plan = value.plan
                    self.save(b)
                }
                self.status = value.waiting ? "Some Macs are still waiting for iCloud files." :
                    (value.count == 1 ? "This Mac is ready. Other Macs join automatically." :
                        "Showing usage from \(value.count) Macs.")
            case .failure(let error):
                self.result = nil
                if case SyncFailure.oversized = error {
                    self.status = "Showing this Mac only. Check the six-Mac limit and usage size."
                } else {
                    self.status = "Showing this Mac only. iCloud will retry automatically."
                }
            }
        }
    }
}
