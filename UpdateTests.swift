import Foundation

@MainActor func updateTests() async throws {
    let digest = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    let dmg = UpdateRelease.Asset(name: "Cost-Lens.dmg", size: 3, digest: digest)
    func release(_ tag: String, draft: Bool = false, beta: Bool = false) -> UpdateRelease {
        UpdateRelease(tagName: tag, isDraft: draft, isPrerelease: beta, assets: [dmg])
    }
    func rejected(_ body: () throws -> Void) {
        do { try body(); preconditionFailure("Unsafe update accepted") } catch {}
    }
    let next = release("v0.12.0")
    let newer = try next.isNewer(than: "0.9.1")
    let same = try next.isNewer(than: "0.12.0")
    let older = try next.isNewer(than: "1.0.0")
    precondition(newer && !same && !older)
    for bad in ["0.12.0", "v0.01.0", "v1.2.3-beta", "v1..2", "v1.-1.3", "--help", "v2.0.0/../"] {
        rejected { _ = try release(bad).isNewer(than: "0.1.0") }
    }
    rejected { _ = try release("v2.0.0", draft: true).isNewer(than: "0.1.0") }
    rejected { _ = try release("v2.0.0", beta: true).isNewer(than: "0.1.0") }
    let data = Data("abc".utf8)
    try next.verify(data)
    rejected { try next.verify(Data("abc!".utf8)) }
    rejected { try next.verify(Data("bad".utf8)) }
    for assets: [UpdateRelease.Asset] in [[], [dmg, dmg], [.init(name: "other", size: 3, digest: digest)],
                                         [.init(name: dmg.name, size: 3, digest: nil)]] {
        rejected {
            try UpdateRelease(tagName: next.tagName, isDraft: false, isPrerelease: false, assets: assets).verify(data)
        }
    }

    precondition(PrivateUpdate.payload == "Cost Lens.app")
    for name in [PrivateUpdate.payload, "ChatGPT Cost Lens.app"] {
        precondition(PrivateUpdate.supported(URL(fileURLWithPath: "/Applications/" + name)))
        precondition(!PrivateUpdate.supported(URL(fileURLWithPath: "/tmp/" + name)))
    }
    precondition(!PrivateUpdate.supported(URL(fileURLWithPath: "/Applications/Other.app")))
    let fm = FileManager.default
    let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build/update-test-\(UUID())")
    let app = folder.appendingPathComponent("Cost Lens.app")
    let staged = folder.appendingPathComponent("staged.app")
    try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    precondition(!PrivateUpdate.supported(app))
    var info = ["CFBundleIdentifier": PrivateUpdate.bundleID, "CFBundleVersion": "25",
                "LSMinimumSystemVersion": "13.0", "CFBundleShortVersionString": next.version]
    func write() throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
    }
    try write()
    let number = try PrivateUpdate.checkBundle(app, version: next.version)
    precondition(number == 25)
    rejected { try PrivateUpdate.verifySignature(app, image: false) }
    rejected { _ = try PrivateUpdate.checkBundle(app, version: "0.11.0") }
    for (key, bad) in [("CFBundleIdentifier", "another.app"), ("CFBundleVersion", "0"),
                       ("LSMinimumSystemVersion", "999.0")] {
        let saved = info[key]
        info[key] = bad
        try write()
        rejected { _ = try PrivateUpdate.checkBundle(app, version: next.version) }
        info[key] = saved
    }
    try fm.createDirectory(at: staged, withIntermediateDirectories: false)
    func hasOld(_ url: URL) -> Bool { fm.fileExists(atPath: url.appendingPathComponent("Contents").path) }
    do {
        try await PrivateUpdate.replace(app, with: staged) {
            precondition(!hasOld(app) && hasOld(staged))
            throw UpdateError.relaunch
        }
        preconditionFailure("Missing rollback")
    } catch UpdateError.relaunch {}
    precondition(hasOld(app) && !hasOld(staged))
    try await PrivateUpdate.replace(app, with: staged) { precondition(!hasOld(app)) }
    precondition(!hasOld(app) && hasOld(staged))
    do {
        try await PrivateUpdate.replace(app, with: folder.appendingPathComponent("missing")) {
            preconditionFailure("Launched a missing app")
        }
        preconditionFailure("Missing replacement should fail")
    } catch UpdateError.installation {}
    print("PASS • update version, digest, app identity, compatibility, atomic replacement and rollback")
}
