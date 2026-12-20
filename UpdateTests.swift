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
    let response = """
    {"tag_name":"v0.15.1","draft":false,"prerelease":false,"assets":[
      {"name":"Cost-Lens.dmg","size":3,"digest":"\(digest)","browser_download_url":"https://example.org/wrong.dmg"}]}
    """
    let published = try JSONDecoder().decode(UpdateRelease.self, from: Data(response.utf8))
    let url = try ReleaseSource.installerURL(published)
    precondition(url.absoluteString == "https://github.com/shimoverse/codex-cost-lens/releases/download/v0.15.1/Cost-Lens.dmg")
    let upToDate = try published.status(installed: "0.15.1", automatic: true)
    let available = try published.status(installed: "0.14.2", automatic: true)
    let manual = try published.status(installed: "0.14.2", automatic: false)
    let ahead = try published.status(installed: "0.16.0", automatic: true)
    precondition(upToDate == "You have the latest GitHub release (v0.15.1).")
    precondition(available.contains("v0.15.1 is available") && available.contains("Close"))
    precondition(manual.contains("Download it from Releases") && !manual.contains("Close"))
    precondition(ahead.contains("ahead") && ahead.contains("v0.15.1"))
    func http(_ code: Int, remaining: String = "1") -> HTTPURLResponse {
        HTTPURLResponse(url: ReleaseSource.latestURL, statusCode: code, httpVersion: nil,
                        headerFields: ["X-RateLimit-Remaining": remaining])!
    }
    try ReleaseSource.validate(http(200))
    for denied in [http(404), http(403), http(500), http(204)] {
        do { try ReleaseSource.validate(denied); preconditionFailure("Invalid server response") }
        catch UpdateError.access {}
    }
    for limited in [http(403, remaining: "0"), http(429)] {
        do { try ReleaseSource.validate(limited); preconditionFailure("Expected a rate limit") }
        catch UpdateError.rateLimited {}
    }
    precondition(ReleaseSource.allowed(URL(string: "https://release-assets.githubusercontent.com/file")))
    for invalid in ["http://github.com", "https://github.com:8080", "https://github.com.example.org",
                    "file:///tmp/update", "https://name@github.com/"] {
        precondition(!ReleaseSource.allowed(URL(string: invalid)))
    }
    rejected { _ = try ReleaseSource.installerURL(release("v0.15.1", draft: true)) }
    rejected { _ = try ReleaseSource.installerURL(release("v0.15.1", beta: true)) }
    for bad in ["0.12.0", "v0.01.0", "v1.2.3-beta", "v1..2", "v1.-1.3", "--help", "v2.0.0/../"] {
        rejected { _ = try release(bad).isNewer(than: "0.1.0") }
        rejected { _ = try ReleaseSource.installerURL(release(bad)) }
    }
    rejected { _ = try release("v2.0.0", draft: true).isNewer(than: "0.1.0") }
    rejected { _ = try release("v2.0.0", beta: true).isNewer(than: "0.1.0") }
    let data = Data("abc".utf8)
    try next.verify(data)
    let tagURL = ReleaseSource.releasesURL.appending(path: "tag/v0.12.0")
    let tag = try ReleaseSource.publicTag(from: tagURL)
    let checksum = Data("\(digest.dropFirst(7))  Cost-Lens.dmg\n".utf8)
    let direct = try ReleaseSource.publicRelease(tag: tag, checksum: checksum, size: 3)
    precondition(direct.tagName == next.tagName)
    try direct.verify(data)
    let directURL = try ReleaseSource.installerURL(direct)
    precondition(directURL.absoluteString == "https://github.com/shimoverse/codex-cost-lens/releases/download/v0.12.0/Cost-Lens.dmg")
    for invalid in [ReleaseSource.publicLatestURL, URL(string: "https://github.com/other/repo/releases/tag/v0.12.0")!,
                    tagURL.appending(path: "extra"), ReleaseSource.releasesURL.appending(path: "tag/v0.12.0-beta"),
                    URL(string: tagURL.absoluteString + "?unexpected=1")!] {
        rejected { _ = try ReleaseSource.publicTag(from: invalid) }
    }
    for invalid in ["", "\(digest.dropFirst(7))  Other.dmg", "bad  Cost-Lens.dmg",
                    "\(digest.dropFirst(7))  Cost-Lens.dmg\nextra"] {
        rejected { _ = try ReleaseSource.publicRelease(tag: tag, checksum: Data(invalid.utf8), size: 3) }
    }
    rejected { _ = try ReleaseSource.publicRelease(tag: tag, checksum: checksum, size: -1) }
    rejected { _ = try ReleaseSource.publicRelease(tag: tag, checksum: checksum, size: 100_000_001) }
    rejected { _ = try ReleaseSource.publicRelease(tag: "v0.12.0-beta", checksum: checksum, size: 3) }
    rejected { try next.verify(Data("abc!".utf8)) }
    rejected { try next.verify(Data("bad".utf8)) }
    for assets: [UpdateRelease.Asset] in [[], [dmg, dmg], [.init(name: "other", size: 3, digest: digest)],
                                         [.init(name: dmg.name, size: 3, digest: nil)],
                                         [.init(name: dmg.name, size: 3, digest: "sha256:" + String(repeating: "z", count: 64))]] {
        rejected {
            _ = try UpdateRelease(tagName: next.tagName, isDraft: false, isPrerelease: false, assets: assets).image()
        }
    }

    precondition(SignedUpdate.payload == "Cost Lens.app")
    for name in [SignedUpdate.payload, "ChatGPT Cost Lens.app"] {
        precondition(SignedUpdate.supported(URL(fileURLWithPath: "/Applications/" + name)))
        let home = FileManager.default.homeDirectoryForCurrentUser
        precondition(SignedUpdate.supported(home.appendingPathComponent("Applications/" + name)))
        precondition(!SignedUpdate.supported(home.appendingPathComponent("Downloads/" + name)))
        precondition(!SignedUpdate.supported(URL(fileURLWithPath: "/tmp/" + name)))
    }
    precondition(!SignedUpdate.supported(URL(fileURLWithPath: "/Applications/Other.app")))
    let fm = FileManager.default
    let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build/update-test-\(UUID())")
    let app = folder.appendingPathComponent("Cost Lens.app")
    let staged = folder.appendingPathComponent("staged.app")
    try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    precondition(!SignedUpdate.supported(app))
    var info = ["CFBundleIdentifier": SignedUpdate.bundleID, "CFBundleVersion": "25",
                "LSMinimumSystemVersion": "13.0", "CFBundleShortVersionString": next.version]
    func write() throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
    }
    try write()
    let number = try SignedUpdate.checkBundle(app, version: next.version)
    precondition(number == 25)
    rejected { try SignedUpdate.verifySignature(app, image: false) }
    rejected { _ = try SignedUpdate.checkBundle(app, version: "0.11.0") }
    for (key, bad) in [("CFBundleIdentifier", "another.app"), ("CFBundleVersion", "0"),
                       ("LSMinimumSystemVersion", "999.0")] {
        let saved = info[key]
        info[key] = bad
        try write()
        rejected { _ = try SignedUpdate.checkBundle(app, version: next.version) }
        info[key] = saved
    }
    try fm.createDirectory(at: staged, withIntermediateDirectories: false)
    func hasOld(_ url: URL) -> Bool { fm.fileExists(atPath: url.appendingPathComponent("Contents").path) }
    do {
        try await SignedUpdate.replace(app, with: staged) {
            precondition(!hasOld(app) && hasOld(staged))
            throw UpdateError.relaunch
        }
        preconditionFailure("Missing rollback")
    } catch UpdateError.relaunch {}
    precondition(hasOld(app) && !hasOld(staged))
    try await SignedUpdate.replace(app, with: staged) { precondition(!hasOld(app)) }
    precondition(!hasOld(app) && hasOld(staged))
    do {
        try await SignedUpdate.replace(app, with: folder.appendingPathComponent("missing")) {
            preconditionFailure("Launched a missing app")
        }
        preconditionFailure("Missing replacement should fail")
    } catch UpdateError.installation {}
    print("PASS • public GitHub releases, versions, errors, redirects, digest, app identity, replacement and rollback")
}
