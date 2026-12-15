import Foundation

// Synthetic, offline fixtures. No chat export, credentials or network required.
func chatExportTests(_ directory: URL) throws {
    typealias Object = [String: Any]
    let files = FileManager.default
    let root = directory.appendingPathComponent("Chat export checks \(UUID().uuidString)")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }

    let first = Date(timeIntervalSince1970: 1_750_003_200)
    let last = first.addingTimeInterval(86_400)
    let period = Period(from: first, to: last)
    let now = first.addingTimeInterval(3_600)
    let instant = now.timeIntervalSince1970
    func message(_ id: String, _ role: String, _ parts: [Any], time: Any? = nil,
                 type: String = "text", extra: Object = [:]) -> Object {
        var row: Object = ["id": id, "author": ["role": role], "create_time": time ?? instant,
                           "content": ["content_type": type, "parts": parts]]
        row.merge(extra) { _, new in new }
        return row
    }
    func chat(_ messages: [Object]) -> Object {
        var nodes: [String: Object] = ["root": ["parent": NSNull(), "message": NSNull()]]
        var key = "root"
        for (n, row) in messages.enumerated() {
            let next = String(n)
            nodes[next] = ["parent": key, "message": row]
            key = next
        }
        // An alternate reply must never enter the selected branch.
        nodes["unused"] = ["parent": "root", "message": message("alternate", "assistant", ["ignored"])]
        return ["mapping": nodes, "current_node": key]
    }
    func write(_ chats: [Object], _ name: String) throws -> URL {
        let path = root.appendingPathComponent(name)
        try files.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: chats).write(to: path)
        return path
    }
    func zip(_ name: String, _ members: [String]) throws -> URL {
        let archive = root.appendingPathComponent(name)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = root
        process.arguments = ["-q", name] + members
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        return archive
    }
    func estimate(_ file: URL, _ at: Date? = nil) throws -> VisibleEstimate {
        try ChatExport.estimate(file, period: period, now: at ?? now)
    }
    func reject(_ file: URL) {
        precondition((try? estimate(file)) == nil, "Unexpected estimate for unsupported data")
    }

    let user = message("q", "user", ["abcd", ["asset_pointer": "image"], "e"],
                       time: first.timeIntervalSince1970, type: "multimodal_text")
    let answer = message("r", "assistant", ["012345678"], extra: [
        "recipient": "all", "channel": "final", "metadata": ["is_visually_hidden_from_conversation": false]
    ])
    let questions = chat([
        user, answer,
        message("sys", "system", ["system"]),
        message("tools", "tool", ["result"]),
        message("hidden", "assistant", ["invisible"], extra: ["metadata": ["is_visually_hidden_from_conversation": true]]),
        message("internal", "assistant", ["quiet"], extra: ["channel": "analysis"]),
        message("call", "assistant", ["search"], extra: ["recipient": "web.run"]),
        message("reason", "assistant", ["thoughts"], type: "thoughts"),
        message("empty", "user", [["asset_pointer": "image"]], type: "multimodal_text"),
        message("old", "assistant", ["old"], time: first.timeIntervalSince1970 - 0.001),
        message("future", "user", ["new"], time: instant + 0.25),
        message("end", "user", ["end"], time: last.timeIntervalSince1970),
        message("unknown", "user", ["text"], time: NSNull()),
        message("bad", "user", ["bad"], time: String(instant)),
        message("", "user", ["no identifier"])
    ])
    let malformed: [Object] = [
        [:], ["mapping": [:], "current_node": "absent"],
        ["mapping": ["cycle": ["parent": "cycle", "message": message("loop", "user", ["loop"])]],
         "current_node": "cycle"],
        ["mapping": ["bad": ["parent": "missing", "message": message("bad", "user", ["orphan"])]],
         "current_node": "bad"]
    ]
    let json = try write([questions, questions] + malformed, "conversations.json")
    let expected = VisibleEstimate(input: 2, output: 3, messages: 2)
    let current = try estimate(json)
    precondition(current == expected)
    let after = try estimate(json, last)
    precondition(after == VisibleEstimate(input: 3, output: 3, messages: 3))
    // A malformed current path must never leave a partially counted branch.
    reject(try write(malformed, "missing.json"))
    let boolTime = try write([chat([message("flag", "user", ["text"], time: true)])], "bool.json")
    let epoch = Period(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 2))
    precondition((try? ChatExport.estimate(boolTime, period: epoch, now: now)) == nil)

    _ = try write([chat([message("other", "assistant", ["abcd"])])], "notes.json")
    let single = try zip("Single file.zip", ["conversations.json", "notes.json"])
    let fromZip = try estimate(single)
    precondition(fromZip == expected)
    let a = "Chat export/conversations-000.json"
    let b = "Chat export/conversations_001.json"
    _ = try write([questions], a)
    _ = try write([chat([user, answer, message("added", "assistant", ["1234"], extra: ["channel": NSNull()])])], b)
    let archive = try zip("Split file.zip", [a, b, "notes.json"])
    try files.removeItem(at: root.appendingPathComponent("Chat export"))
    let split = try estimate(archive)
    precondition(split == VisibleEstimate(input: 2, output: 4, messages: 3))
    precondition(!files.fileExists(atPath: root.appendingPathComponent("Chat export").path))
    reject(try zip("No chats.zip", ["notes.json"]))

    let corrupt = root.appendingPathComponent("broken.zip")
    try Data("not a zip".utf8).write(to: corrupt)
    reject(corrupt)
    let invalid = root.appendingPathComponent("broken.json")
    try Data("[]".utf8).write(to: invalid)
    reject(invalid)
    try Data("{".utf8).write(to: invalid)
    reject(invalid)
    let oversized = try FileHandle(forWritingTo: invalid)
    try oversized.truncate(atOffset: 64 * 1024 * 1024 + 1)
    try oversized.close()
    do {
        _ = try estimate(invalid)
        preconditionFailure("An oversized JSON file was read")
    } catch ChatExport.Failure.tooLarge {}
    let alias = root.appendingPathComponent("symlink.json")
    try files.createSymbolicLink(at: alias, withDestinationURL: json)
    reject(alias)
    reject(root)
    print("PASS • local JSON and ZIP chat estimates, date limits, selected branches, duplicate IDs and hidden messages")
}
