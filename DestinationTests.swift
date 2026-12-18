import Foundation

@MainActor
func destinationTests() {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("cost-lens-" + UUID().uuidString)
    let project = root.appendingPathComponent("Sample #1 %2F sample", isDirectory: true)
    let file = root.appendingPathComponent("script")
    let alias = root.appendingPathComponent("shortcut")
    let package = root.appendingPathComponent("Tool.app")
    try! fm.createDirectory(at: project, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try! fm.createDirectory(at: package, withIntermediateDirectories: true)
    try! Data().write(to: file)
    try! fm.createSymbolicLink(at: alias, withDestinationURL: project)

    var opens = [(URL, URL)]()
    let capture: Destinations.Open = { target, app, done in
        opens.append((target, app))
        done(true)
    }
    let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    let unavailable = Destinations(candidates: [finder, package], open: capture)
    let id = UUID(uuidString: "12345678-9ABC-4DEF-ABCD-1234567890AB")!
    precondition(Destinations.chatURL(id).absoluteString == "codex://threads/12345678-9abc-4def-abcd-1234567890ab")
    precondition(!unavailable.canOpenChat(id))
    unavailable.openChat(id) { precondition(!$0) }
    let installed = Destinations(open: capture)
    precondition(!installed.canOpenChat(nil))
    installed.openChat(nil) { precondition(!$0) }
    for bad: String? in [nil, "", "/", ".", "https://example.org", "file:///tmp", "//server/share",
                         project.path + "\0", project.path + "/..", file.path, alias.path, package.path, root.path + "/missing"] {
        precondition(!installed.canOpenFolder(bad))
        installed.openFolder(bad) { precondition(!$0) }
    }
    precondition(opens.isEmpty)
    precondition(installed.canOpenFolder(project.path))
    installed.openFolder(project.path) { precondition($0) }
    precondition(opens.count == 1 && opens[0].0.path == project.path && opens[0].1 == finder)
    try! fm.removeItem(at: project)
    installed.openFolder(project.path) { precondition(!$0) }
    precondition(opens.count == 1)
    if installed.canOpenChat(id) {
        installed.openChat(id) { precondition($0) }
        precondition(opens.count == 2 && opens[1].0 == Destinations.chatURL(id))
        precondition(Bundle(url: opens[1].1)?.bundleIdentifier == "com.openai.codex")
    }
    print("PASS • local folders, signed chat destinations and unavailable targets")
}
