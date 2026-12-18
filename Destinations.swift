import AppKit
import Security

/// Only explicit, local destinations. A project path is never a launch URL,
/// and a thread ID is never sent to the default browser or a generic handler.
@MainActor
final class Destinations {
    typealias Open = (URL, URL, @escaping (Bool) -> Void) -> Void
    private let app: URL?
    private let open: Open
    private static let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

    init(candidates: [URL]? = nil, open: Open? = nil) {
        let handlers = candidates ?? NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "codex://settings")!)
        app = handlers.first(where: Self.isCodex)
        self.open = open ?? Self.launch
    }

    var appName: String {
        app.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String } ?? "Codex"
    }

    func canOpenChat(_ id: UUID?) -> Bool { id != nil && app != nil }
    func canOpenFolder(_ path: String?) -> Bool { Self.folder(path) != nil }

    func openChat(_ id: UUID?, completion: @escaping (Bool) -> Void) {
        guard let app, let id, Self.isCodex(app) else { return completion(false) }
        open(Self.chatURL(id), app, completion)
    }

    func openFolder(_ path: String?, completion: @escaping (Bool) -> Void) {
        guard let url = Self.folder(path) else { return completion(false) }
        open(url, Self.finder, completion)
    }

    static func chatURL(_ id: UUID) -> URL {
        // https://learn.chatgpt.com/docs/reference/commands#deep-links
        URL(string: "codex://threads/" + id.uuidString.lowercased())!
    }

    // Both ChatGPT for Mac and Codex for Mac register this URL scheme.
    // Match the signed executable, even if a different app claims the scheme.
    private static func isCodex(_ url: URL) -> Bool {
        let rule = #"identifier "com.openai.codex" and anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2""#
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard url.isFileURL, SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement) == errSecSuccess
    }

    private static func folder(_ path: String?) -> URL? {
        guard let path, path.first == "/", path.utf8.count <= 4096, path != "/", !path.contains("//"),
              !path.contains("\0"), !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .volumeIsLocalKey])
        guard values?.isDirectory == true, values?.volumeIsLocal == true, values?.isPackage == false,
              values?.isSymbolicLink == false else { return nil }
        return url
    }

    private static func launch(_ target: URL, _ application: URL, _ completion: @escaping (Bool) -> Void) {
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        NSWorkspace.shared.open([target], withApplicationAt: application, configuration: config) { app, error in
            let success = app != nil && error == nil
            DispatchQueue.main.async { completion(success) }
        }
    }
}
