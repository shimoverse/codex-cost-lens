import AppKit
import Combine
import CryptoKit

struct UpdateRelease: Decodable {
    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name", isDraft = "draft", isPrerelease = "prerelease", assets
    }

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

    func status(installed: String, automatic: Bool) throws -> String {
        if try isNewer(than: installed) {
            let action = automatic ? "Close the menu and dashboard to install it." : "Download it from Releases."
            return "v\(version) is available. " + action
        }
        if installed == version { return "You have the latest GitHub release (v\(version))." }
        return "This Mac is ahead of the latest GitHub release (v\(version))."
    }

    func image() throws -> Asset {
        let matches = assets.filter { $0.name == "Cost-Lens.dmg" }
        guard matches.count == 1, let asset = matches.first, (1...100_000_000).contains(asset.size),
              let digest = asset.digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71,
              digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase }) else {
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
    case access, rateLimited, invalid, installation, relaunch, rollback
}

// Public releases only. Never use a browser session, saved credentials or URLs from release metadata.
private final class ReleaseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(ReleaseSource.allowed(request.url) ? request : nil)
    }
}

enum ReleaseSource {
    static let latestURL = URL(string: "https://api.github.com/repos/shimoverse/codex-cost-lens/releases/latest")!
    static let releasesURL = URL(string: "https://github.com/shimoverse/codex-cost-lens/releases")!
    static let publicLatestURL = releasesURL.appending(path: "latest")

    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host else { return false }
        return ["api.github.com", "github.com", "release-assets.githubusercontent.com",
                "objects.githubusercontent.com"].contains(host)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config, delegate: ReleaseRedirects(), delegateQueue: nil)
    }()

    static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, allowed(http.url) else { throw UpdateError.invalid }
        if http.statusCode == 429 || (http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
            throw UpdateError.rateLimited
        }
        guard http.statusCode == 200 else { throw UpdateError.access }
    }

    private static func request(_ url: URL, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("ChatGPT-Cost-Lens", forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return request
    }

    private static func head(_ url: URL) async throws -> URLResponse {
        let (_, response) = try await session.data(for: request(url, method: "HEAD"))
        try validate(response)
        return response
    }

    private static func download(_ url: URL, limit: Int) async throws -> URL {
        let (file, response) = try await session.download(for: request(url))
        do {
            try validate(response)
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...limit).contains(size) else { throw UpdateError.invalid }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    static func latest() async throws -> UpdateRelease {
        // Public release links do not consume the anonymous REST API quota.
        // Pin both assets to the resolved tag so a newly published release
        // cannot mix a checksum from one version with the DMG from another.
        do {
            return try await publicLatest()
        } catch UpdateError.access, is URLError {
            // The REST response is still useful if a public asset link is
            // temporarily unavailable. Invalid metadata always fails closed.
            return try await apiLatest()
        }
    }

    static func publicTag(from url: URL?) throws -> String {
        guard let url, allowed(url) else { throw UpdateError.invalid }
        let tag = url.lastPathComponent
        guard tag.hasPrefix("v"), url == releasesURL.appending(path: "tag/\(tag)") else {
            throw UpdateError.invalid
        }
        _ = try UpdateRelease.components(String(tag.dropFirst()))
        return tag
    }

    static func publicRelease(tag: String, checksum: Data, size: Int64) throws -> UpdateRelease {
        guard tag.hasPrefix("v"), (1...100_000_000).contains(size),
              let line = String(data: checksum, encoding: .utf8) else { throw UpdateError.invalid }
        _ = try UpdateRelease.components(String(tag.dropFirst()))
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard fields.count == 2, fields[1] == "Cost-Lens.dmg" else { throw UpdateError.invalid }
        let release = UpdateRelease(tagName: tag, isDraft: false, isPrerelease: false,
                                    assets: [.init(name: "Cost-Lens.dmg", size: Int(size),
                                                   digest: "sha256:" + fields[0])])
        _ = try release.image()
        return release
    }

    static func publicLatest() async throws -> UpdateRelease {
        let tag = try publicTag(from: await head(publicLatestURL).url)
        let image = releasesURL.appending(path: "download/\(tag)/Cost-Lens.dmg")
        let file = try await download(image.appendingPathExtension("sha256"), limit: 1_024)
        defer { try? FileManager.default.removeItem(at: file) }
        let checksum = try Data(contentsOf: file)
        let size = try await head(image).expectedContentLength
        return try publicRelease(tag: tag, checksum: checksum, size: size)
    }

    private static func apiLatest() async throws -> UpdateRelease {
        let file = try await download(latestURL, limit: 2_000_000)
        defer { try? FileManager.default.removeItem(at: file) }
        let release = try JSONDecoder().decode(UpdateRelease.self, from: Data(contentsOf: file))
        _ = try release.image()
        return release
    }

    static func installerURL(_ release: UpdateRelease) throws -> URL {
        guard release.tagName.hasPrefix("v"), !release.isDraft, !release.isPrerelease else { throw UpdateError.invalid }
        _ = try UpdateRelease.components(release.version)
        return releasesURL.appending(path: "download/\(release.tagName)/\(try release.image().name)")
    }

    static func downloadInstaller(_ release: UpdateRelease, to image: URL) async throws {
        let file = try await download(installerURL(release), limit: release.image().size)
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.moveItem(at: file, to: image)
    }
}

enum SignedUpdate {
    static let bundleID = "local.costlens.CodexMeter"
    private static let identity = """
        anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and \
        certificate leaf[field.1.2.840.113635.100.6.1.13] exists and \
        certificate leaf[subject.OU] = "T7Y3Y5NAVD" and notarized
        """

    // Keep the original payload name for Macs running older updaters.
    static let payload = "Cost Lens.app"

    // Alerts and updates must agree on both the system and per-user install paths.
    static var installLocations: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")].flatMap { folder in
            [payload, "ChatGPT Cost Lens.app"].map { folder.appendingPathComponent($0, isDirectory: true) }
        }
    }

    static func supported(_ app: URL) -> Bool {
        installLocations.contains { $0.path == app.path }
            && app.resolvingSymlinksInPath().path == app.path
    }

    private static func run(_ binary: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory()]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: timeout)
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationStatus == 0 else { throw UpdateError.invalid }
    }

    static func verifySignature(_ url: URL, image: Bool) throws {
        guard url.resolvingSymlinksInPath().path == url.path else { throw UpdateError.invalid }
        let requirement = identity + (image ? "" : " and identifier \"\(bundleID)\"")
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "-R=" + requirement, url.path])
        let policy = image ? ["open", "--context", "context:primary-signature"] : ["execute"]
        try run("/usr/sbin/spctl", ["--assess", "--type"] + policy + [url.path])
    }

    static func latest(app: URL) async throws -> UpdateRelease {
        guard supported(app) else { throw UpdateError.installation }
        try verifySignature(app, image: false)
        return try await ReleaseSource.latest()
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
    static func stage(_ release: UpdateRelease, app: URL, current: String) async throws -> URL {
        let fm = FileManager.default
        guard supported(app), try release.isNewer(than: current),
              fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw UpdateError.installation }
        let asset = try release.image()
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                appropriateFor: app, create: true).resolvingSymlinksInPath()
        do {
            let image = folder.appendingPathComponent(asset.name)
            try await ReleaseSource.downloadInstaller(release, to: image)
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
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"]) }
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
    private var lastCheck: Date?
    private static let preference = "automaticUpdates"
    let supported = Bundle.main.bundleIdentifier == SignedUpdate.bundleID && SignedUpdate.supported(Bundle.main.bundleURL)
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
        schedule(after: 30)
    }

    func refreshWhenOpened() {
        if automatic, lastCheck.map({ Date().timeIntervalSince($0) < 60 }) != true { checkNow() }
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
        lastCheck = Date()
        status = "Checking GitHub for the latest release…"
        let app = self.app, current = Self.version
        Task {
            var next: TimeInterval = 24 * 3600
            defer { busy = false; schedule(after: next) }
            do {
                let release = try await SignedUpdate.latest(app: app)
                status = try release.status(installed: current, automatic: automatic)
                guard try release.isNewer(than: current), automatic else { return }
                while automatic && !idle() { try await Task.sleep(for: .seconds(10)) }
                guard automatic else {
                    status = try release.status(installed: current, automatic: false)
                    return
                }
                status = "Preparing version \(release.version)…"
                let staged = try await SignedUpdate.stage(release, app: app, current: current)
                var preserve = false
                defer { if !preserve { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) } }
                guard automatic, idle() else {
                    status = try release.status(installed: current, automatic: automatic)
                    next = 300
                    return
                }
                var ready = false
                do {
                    try await SignedUpdate.replace(app, with: staged) {
                        ready = try await SignedUpdate.relaunch(app)
                    }
                } catch UpdateError.rollback {
                    preserve = true
                    throw UpdateError.rollback
                }
                preserve = true
                if ready { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
                NSApp.terminate(nil)
            } catch UpdateError.rateLimited {
                status = "GitHub’s update limit was reached. Try again later or open Releases."
                next = 3600
            } catch UpdateError.access, is URLError {
                status = "Couldn’t reach GitHub. Try again or open Releases."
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
