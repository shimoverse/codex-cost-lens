import AppKit
import Combine
import CryptoKit

// The private repository uses the Mac's existing GitHub CLI session. ChatGPT Cost Lens
// neither handles credentials nor launches a browser or an interactive login.
struct UpdateRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let size: Int
        let digest: String?
    }
    let tagName: String
    let isDraft: Bool
    let isPrerelease: Bool
    let assets: [Asset]
    var version: String { String(tagName.dropFirst()) }

    static func components(_ string: String) throws -> [Int] {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw UpdateError.invalid }
        return try parts.map {
            guard $0.count <= 9, let value = Int($0), value >= 0,
                  String(value) == $0 else { throw UpdateError.invalid }
            return value
        }
    }

    func isNewer(than current: String) throws -> Bool {
        guard tagName.hasPrefix("v"), !isDraft, !isPrerelease else { throw UpdateError.invalid }
        return try Self.components(current).lexicographicallyPrecedes(Self.components(version))
    }

    func image() throws -> Asset {
        let matches = assets.filter { $0.name == "Cost-Lens.dmg" }
        guard matches.count == 1, let asset = matches.first, (1...100_000_000).contains(asset.size),
              let digest = asset.digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71 else {
            throw UpdateError.invalid
        }
        return asset
    }

    func verify(_ data: Data) throws {
        let asset = try image()
        guard data.count == asset.size,
              asset.digest == "sha256:" + SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined()
        else { throw UpdateError.invalid }
    }
}

enum UpdateError: Error {
    case access, invalid, installation, relaunch, rollback
}

enum PrivateUpdate {
    static let bundleID = "local.costlens.CodexMeter"
    static let repo = "github.com/shimoverse/codex-cost-lens"
    static var gh: String? {
        ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    private static let identity = """
        anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and \
        certificate leaf[field.1.2.840.113635.100.6.1.13] exists and \
        certificate leaf[subject.OU] = "T7Y3Y5NAVD" and notarized
        """

    // Keep the original payload name for Macs running older updaters.
    static let payload = "Cost Lens.app"

    static func supported(_ app: URL) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = ["/Applications", home.appendingPathComponent("Applications").path]
        return [payload, "ChatGPT Cost Lens.app"].contains(app.lastPathComponent)
            && folders.contains(app.deletingLastPathComponent().path)
            && app.resolvingSymlinksInPath().path == app.path
    }

    @discardableResult
    private static func run(_ binary: String, _ arguments: [String], failure: UpdateError = .invalid) throws -> Data {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(),
                               "GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw failure }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: timeout)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationStatus == 0 else { throw failure }
        return data
    }

    static func verifySignature(_ url: URL, image: Bool) throws {
        guard url.resolvingSymlinksInPath().path == url.path else { throw UpdateError.invalid }
        let requirement = identity + (image ? "" : " and identifier \"\(bundleID)\"")
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "-R=" + requirement, url.path])
        let policy = image ? ["open", "--context", "context:primary-signature"] : ["execute"]
        try run("/usr/sbin/spctl", ["--assess", "--type"] + policy + [url.path])
    }

    static func latest(app: URL, version: String) throws -> UpdateRelease? {
        guard supported(app), let gh else { throw UpdateError.access }
        try verifySignature(app, image: false)
        let data = try run(gh, ["release", "view", "--repo", repo, "--json",
                                "tagName,isPrerelease,isDraft,assets"], failure: .access)
        let release = try JSONDecoder().decode(UpdateRelease.self, from: data)
        return try release.isNewer(than: version) ? release : nil
    }

    static func checkBundle(_ app: URL, version: String) throws -> Int {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        guard info?["CFBundleIdentifier"] as? String == bundleID,
              info?["CFBundleShortVersionString"] as? String == version,
              let build = info?["CFBundleVersion"] as? String, let number = Int(build), number > 0,
              let minimum = info?["LSMinimumSystemVersion"] as? String else { throw UpdateError.invalid }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let required = try UpdateRelease.components(minimum.split(separator: ".").count == 2 ? minimum + ".0" : minimum)
        guard ![os.majorVersion, os.minorVersion, os.patchVersion].lexicographicallyPrecedes(required)
        else { throw UpdateError.invalid }
        return number
    }

    // The replacement directory is private and on the same volume as the
    // installed app. It remains ours until a successful launch or rollback.
    static func stage(_ release: UpdateRelease, app: URL, current: String) throws -> URL {
        let fm = FileManager.default
        guard supported(app), try release.isNewer(than: current), let gh,
              fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw UpdateError.installation }
        let asset = try release.image()
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                appropriateFor: app, create: true).resolvingSymlinksInPath()
        do {
            let image = folder.appendingPathComponent(asset.name)
            try run(gh, ["release", "download", release.tagName, "--repo", repo,
                         "--pattern", asset.name, "--dir", folder.path], failure: .access)
            return try verifiedCandidate(release, image: image, app: app, current: current)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    static func verifiedCandidate(_ release: UpdateRelease, image: URL, app: URL, current: String) throws -> URL {
        let fm = FileManager.default, folder = image.deletingLastPathComponent()
        let mount = folder.appendingPathComponent("disk")
        let staged = folder.appendingPathComponent(app.lastPathComponent)
        try release.verify(Data(contentsOf: image, options: .mappedIfSafe))
        try verifySignature(image, image: true)
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        try run("/usr/bin/hdiutil", ["attach", image.path, "-readonly", "-nobrowse", "-quiet",
                                    "-noautoopen", "-mountpoint", mount.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"]) }
        let source = mount.appendingPathComponent(payload)
        guard source.resolvingSymlinksInPath().path == source.path else { throw UpdateError.invalid }
        try fm.copyItem(at: source, to: staged)
        try verifySignature(staged, image: false)
        try verifySignature(app, image: false)
        guard try checkBundle(staged, version: release.version) > checkBundle(app, version: current)
        else { throw UpdateError.invalid }
        return staged
    }

    @MainActor static func replace(_ app: URL, with staged: URL, launch: () async throws -> Void) async throws {
        // Never unlink the working app. One filesystem operation swaps both
        // names, and the same operation restores the old copy if opening fails.
        func swap() -> Bool { renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) == 0 }
        guard swap() else { throw UpdateError.installation }
        do { try await launch() }
        catch {
            guard swap() else { throw UpdateError.rollback }
            throw UpdateError.relaunch
        }
    }

    @MainActor static func relaunch(_ app: URL) async throws -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        config.promptsUserIfNeeded = false
        let launched = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
        guard launched.processIdentifier != getpid(), launched.bundleIdentifier == Bundle.main.bundleIdentifier,
              launched.bundleURL?.standardizedFileURL.path == app.path else { throw UpdateError.relaunch }
        // Launch Services may return before startup completes. Roll back early
        // exits, but never replace the bundle underneath a slow, live process.
        for _ in 0..<40 {
            if launched.isTerminated || launched.isFinishedLaunching { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        try await Task.sleep(for: .seconds(1))
        guard !launched.isTerminated else { throw UpdateError.relaunch }
        return launched.isFinishedLaunching
    }
}

@MainActor final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    private let app = Bundle.main.bundleURL
    private var idle: (() -> Bool)?
    private var timer: Timer?
    private static let preference = "automaticUpdates"
    let supported = Bundle.main.bundleIdentifier == PrivateUpdate.bundleID && PrivateUpdate.supported(Bundle.main.bundleURL)
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published var automatic = UserDefaults.standard.object(forKey: AppUpdates.preference) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: Self.preference)
            if !busy { schedule(after: 1) }
        }
    }

    func start(whenIdle: @escaping () -> Bool) {
        idle = whenIdle
        guard supported else { status = "Install the signed app in Applications to get updates."; return }
        if PrivateUpdate.gh == nil { status = "Updates need GitHub CLI with access to ChatGPT Cost Lens." }
        schedule(after: 30)
    }

    private func schedule(after seconds: TimeInterval) {
        timer?.invalidate()
        guard supported, automatic, idle != nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in if self?.automatic == true { self?.checkNow() } }
        }
    }

    func checkNow() {
        guard let idle, supported, !busy else { return }
        timer?.invalidate()
        busy = true
        status = "Checking for updates…"
        let app = self.app, current = Self.version
        Task {
            var next: TimeInterval = 24 * 3600
            defer { busy = false; schedule(after: next) }
            do {
                let found = try await Task.detached(priority: .utility) {
                    try PrivateUpdate.latest(app: app, version: current)
                }.value
                guard let release = found else { status = "ChatGPT Cost Lens is up to date."; return }
                let available = "Version \(release.version) is available."
                status = available + " It will install when ChatGPT Cost Lens windows close."
                while automatic && !idle() { try await Task.sleep(for: .seconds(10)) }
                guard automatic else { status = available; return }
                status = "Preparing version \(release.version)…"
                let staged = try await Task.detached(priority: .utility) {
                    try PrivateUpdate.stage(release, app: app, current: current)
                }.value
                var preserve = false
                defer { if !preserve { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) } }
                guard automatic, idle() else { status = available; next = 300; return }
                var ready = false
                do {
                    try await PrivateUpdate.replace(app, with: staged) {
                        ready = try await PrivateUpdate.relaunch(app)
                    }
                } catch UpdateError.rollback {
                    preserve = true
                    throw UpdateError.rollback
                }
                preserve = true
                if ready { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
                NSApp.terminate(nil)
            } catch UpdateError.access {
                status = "Check your connection and GitHub CLI access to ChatGPT Cost Lens."
                next = 3600
            } catch UpdateError.rollback {
                status = "Restart failed. Reinstall ChatGPT Cost Lens from GitHub."
            } catch UpdateError.relaunch {
                status = "Restart failed. Your previous version was restored."
            } catch {
                status = "Couldn’t verify or install the update. Your version is unchanged."
            }
        }
    }
}
