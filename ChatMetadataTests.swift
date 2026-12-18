import Foundation

func testChatMetadata(_ root: URL) throws {
    let fm = FileManager.default
    let home = root.appendingPathComponent("chat-catalog-" + UUID().uuidString)
    let sessions = home.appendingPathComponent("sessions")
    let archive = home.appendingPathComponent("archived_sessions")
    let index = home.appendingPathComponent("session_index.jsonl")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    try fm.createDirectory(at: archive, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: home) }
    let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-15))
    let account = syncScope("person", "team")!
    let scanner = Scanner()
    func write(_ name: String, _ body: String) throws {
        try Data(body.utf8).write(to: sessions.appendingPathComponent("rollout-\(name).jsonl"))
    }
    func session(_ id: String, _ details: String = "") -> String {
        #"{"timestamp":"\#(stamp)","type":"session_meta","payload":{"model_provider":"openai","creator_user_id":"person","creator_account_id":"team","session_id":"root","id":"\#(id)"\#(details)}}"# + "\n"
    }
    func call(_ turn: String, _ n: Int = 1, cwd: String = "/workspace/fallback") -> String {
        """
        {"timestamp":"\(stamp)","type":"turn_context","payload":{"turn_id":"\(turn)","cwd":"\(cwd)","model":"gpt-6.2-sol"}}
        {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\(800*n),"output_tokens":\(80*n)},"last_token_usage":{"input_tokens":800,"cached_input_tokens":100,"output_tokens":80}}}}

        """
    }
    func label(_ snapshot: Snapshot, _ turn: String, _ n: Int = 1) -> ChatLabel? {
        snapshot.chatLabels.first { $0.key.identity == digest("\(turn)|\(stamp)|\(880*n)") }?.value
    }
    let main = session("main", #","cwd":"/private-marker/./site/../app/""#) + call("base")
    let child = session("agent", #","source":{"subagent":{"thread_spawn":{"parent_thread_id":"main"}}},"cwd":"/agent""#)
    let grandchild = session("nested", #","thread_source":"subagent","parent_thread_id":"agent""#)
    let branch = session("branch", #","forked_from_id":"main","parent_thread_id":"main","cwd":"/other/app""#)
    try write("main", main)
    try write("extra", child + call("child") + grandchild + call("nested"))
    try write("branch", branch + call("base") + call("fork", 2))
    try write("fork-again", session("another-branch", #","forked_from_id":"branch""#) + call("base") + call("fork", 2))
    try write("same-folder", session("third", #","cwd":"/private-marker/app""#) + call("third"))
    try write("fallback", session("fallback", #","cwd":false,"source":42"#) +
              call("fallback") + call("move", 2, cwd: "/workspace/other"))
    try write("absent", session("no-folder", #","cwd":"/""#) + call("none", cwd: ""))
    try write("lost-id", session("") + call("lost"))
    try write("conflict-a", session("a") + call("conflict"))
    try write("conflict-b", session("b") + call("conflict"))
    try write("cycle", session("x", #","thread_source":"subagent","parent_thread_id":"y""#) + call("x") +
              session("y", #","thread_source":"subagent","parent_thread_id":"x""#) + call("y"))
    let original = scanner.scan(root: home)
    precondition(original.issues == 0 && original.events.count == 12)
    precondition(original.chatLabels.count == 10)
    let base = label(original, "base")!
    precondition(base.title == nil && base.id.count == 64 && base.projectName == "app")
    precondition(base == label(original, "child") && base == label(original, "nested"))
    precondition(base.projectID == label(original, "third")?.projectID)
    precondition(base.id != label(original, "third")?.id)
    precondition(base.id != label(original, "fork", 2)?.id && base.projectID != label(original, "fork", 2)?.projectID)
    precondition(label(original, "x")?.id != label(original, "y")?.id)
    precondition(label(original, "fallback")?.projectName == "fallback")
    precondition(label(original, "fallback") == label(original, "move", 2))
    precondition(label(original, "none")?.projectID == "" && label(original, "none")?.projectName == "No project")
    precondition(label(original, "lost") == nil && label(original, "conflict") == nil)
    precondition(original.events.allSatisfy { $0.owner == account })
    let usage = original.windows(1)[4]
    precondition(usage.requests == 12 && usage.work.requests == 10 && abs(usage.total - 12 * 0.00221) < 1e-10)
    precondition(usage.work.projects.filter { $0.name.hasPrefix("app") }.count == 2)
    precondition(usage.work.chats.first { $0.id == base.id }?.agentCount == 2)
    precondition(usage.work.chats.allSatisfy { $0.threadID == nil }) // Non-UUID metadata
    precondition(usage.work.projects.allSatisfy { $0.folderPath == nil })

    // Reuse the real compressed reader and independently change only the title index.
    let zstd = Process()
    let prefix = ProcessInfo.processInfo.environment["ZSTD_ROOT"] ?? "/opt/homebrew/opt/zstd"
    zstd.executableURL = URL(fileURLWithPath: prefix).appendingPathComponent("bin/zstd")
    let raw = sessions.appendingPathComponent("rollout-main.jsonl")
    zstd.arguments = ["-q", "-f", "-o", archive.appendingPathComponent("rollout-copy.jsonl.zst").path, raw.path]
    try zstd.run()
    zstd.waitUntilExit()
    precondition(zstd.terminationStatus == 0)
    try fm.removeItem(at: raw)
    let names = """
    {"id":"main","thread_name":"Old title"}
    {"id":"main","thread_name":"  Current\\ntitle   "}
    {"id":"main","thread_name":" "}
    {"id":"main","thread_name":"\(String(repeating:"q", count: 40000))"}
    {"id":"agent","thread_name":"Agent task"}
    {"id":"branch","thread_name":"Own work"}
    {"id":"main","thread_name":
    """
    try Data(names.utf8).write(to: index)
    let named = scanner.scan(root: home)
    precondition(named.chatLabels.count == 10 && named.windows(1)[4].total == usage.total)
    precondition(label(named, "base")?.title == "Current title" && label(named, "nested")?.title == "Current title")
    precondition(label(named, "fork", 2)?.title == "Own work")
    try Data(#"{"id":"main","thread_name":"Renamed"}"#.utf8).write(to: index)
    precondition(label(scanner.scan(root: home), "base")?.title == "Renamed")
    let renamed = home.appendingPathComponent("renamed")
    try fm.moveItem(at: index, to: renamed)
    try fm.createSymbolicLink(at: index, withDestinationURL: renamed)
    precondition(label(scanner.scan(root: home), "base")?.title == nil)
    try fm.removeItem(at: index)
    try fm.moveItem(at: renamed, to: index)

    // The unscoped title index must never pick one workspace's name for another.
    let invalid = session("main", #","account_scoped":null"#).replacingOccurrences(of: "team", with: "another")
    try write("invalid", invalid + call("invalid"))
    let blocked = scanner.scan(root: home).localView(online: true, scope: account)
    precondition(label(blocked, "base")?.title == nil && blocked.events.count == original.events.count)
    try fm.removeItem(at: sessions.appendingPathComponent("rollout-invalid.jsonl"))
    let badEnvelope = #"{"timestamp":"\#(stamp)","type":"session_meta","payload":false}"# + "\n"
    try write("bad-envelope", session("main") + badEnvelope + call("after-bad-envelope"))
    let afterBad = scanner.scan(root: home)
    precondition(afterBad.issues == 1 && label(afterBad, "after-bad-envelope") == nil)
    precondition(afterBad.localView(online: true, scope: account).events.count == original.events.count)
    try fm.removeItem(at: sessions.appendingPathComponent("rollout-bad-envelope.jsonl"))
    let twin = archive.appendingPathComponent("rollout-extra.jsonl")
    try Data(child.utf8).write(to: twin)
    let duplicate = scanner.scan(root: home)
    precondition(label(duplicate, "base")?.title == "Renamed")
    try fm.removeItem(at: twin)
    try write("copy", main)
    precondition(label(scanner.scan(root: home), "base")?.title == nil)
    try fm.removeItem(at: sessions.appendingPathComponent("rollout-copy.jsonl"))
    let workspace = session("main", #","cwd":"/other-workspace/app""#).replacingOccurrences(of: "team", with: "another")
    try write("alternate", workspace + call("alternate"))
    try write("orphan", child.replacingOccurrences(of: "team", with: "third") + call("orphan"))
    let mixed = scanner.scan(root: home)
    precondition(label(mixed, "base")?.title == nil && label(mixed, "alternate")?.title == nil)
    precondition(label(mixed, "base")?.id != label(mixed, "alternate")?.id)
    precondition(label(mixed, "orphan")?.id != base.id)
    let filtered = mixed.localView(online: true, scope: account)
    precondition(filtered.chatLabels.count == 10 && filtered.chatLabels.values.allSatisfy { $0.title == nil })
    precondition(mixed.localView(online: true, scope: nil).chatLabels.isEmpty)
    let ambiguous = session("legacy", #","cwd":"/private/legacy""#).replacingOccurrences(of: "person", with: "")
    try write("legacy", ambiguous + call("legacy"))
    try Data(#"{"id":"legacy","thread_name":"Unverified"}"#.utf8).write(to: index)
    let unknown = label(scanner.scan(root: home), "legacy")!
    precondition(unknown.projectID.isEmpty && unknown.title == nil)

    // Only a unique, verified root can be opened. A child contributes just
    // once in a period even when it serves several requests for its parent.
    let uuid = UUID(uuidString: "019abcde-baaa-7ccc-8888-000000000001")!
    let rawID = uuid.uuidString.lowercased()
    let folder = #","cwd":"/work/./sample/../private-folder/""#
    let local = session(rawID, folder)
    func forkedAgent() -> String {
        session(UUID().uuidString, #","thread_source":"subagent","parent_thread_id":"\#(rawID)","forked_from_id":"\#(rawID)""#)
            + local + call("parent")
    }
    let oldStamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-35 * 86400))
    let past = (session(UUID().uuidString, #","thread_source":"subagent","parent_thread_id":"\#(rawID)""#)
        + call("older")).replacingOccurrences(of: stamp, with: oldStamp)
    try write("openable", local + call("parent") + past)
    try write("agent-with-usage", forkedAgent() + call("agent-now", 2) + call("agent-again", 3))
    try write("replayed-only", forkedAgent())
    let eligible = scanner.scan(root: home).localView(online: true, scope: account)
    let parent = label(eligible, "parent")!
    let contributor = label(eligible, "agent-now", 2)!
    precondition(parent.threadID == uuid && contributor.threadID == uuid)
    precondition(parent == contributor && Set([parent, contributor]).count == 1)
    let summary = eligible.windows(1)[MenuPeriod.rolling.rawValue].work
    let project = summary.projects.first { $0.id == parent.projectID }!
    precondition(project.folderPath == "/work/private-folder" && project.chats.count == 1)
    precondition(project.chats[0].threadID == uuid && project.chats[0].agentCount == 1)
    precondition(project.chats[0].requests == 3)
    let history = eligible.windows(1, includeArchive: true).last!.work
    precondition(history.chats.first { $0.id == parent.id }?.agentCount == 2)
    let device = UUID()
    let withActions = try SyncBatch(eligible, device: device, scope: account, includeHermes: false)
    var stripped = eligible
    stripped.chatLabels.removeAll()
    let withoutActions = try SyncBatch(stripped, device: device, scope: account, includeHermes: false)
    precondition(withActions.bytes == withoutActions.bytes)

    let unverified = session(UUID().uuidString, folder).replacingOccurrences(of: "person", with: "")
    try write("unverified", unverified + call("without-owner"))
    let unavailable = label(scanner.scan(root: home), "without-owner")!
    precondition(unavailable.threadID == nil && unavailable.folderPath == nil)
    try write("alternate-case", session(uuid.uuidString, folder).replacingOccurrences(of: "team", with: "other"))
    let collision = scanner.scan(root: home).localView(online: true, scope: account)
    precondition(label(collision, "parent")?.threadID == nil && label(collision, "agent-now", 2)?.folderPath == nil)
    try write("alternate-case", local.replacingOccurrences(of: "team", with: "other"))
    let duplicateID = scanner.scan(root: home).localView(online: true, scope: account)
    precondition(label(duplicateID, "parent")?.threadID == nil && label(duplicateID, "parent")?.folderPath == nil)
    try write("alternate-case", local.replacingOccurrences(of: "person", with: ""))
    let ambiguousOwner = scanner.scan(root: home).localView(online: true, scope: account)
    precondition(label(ambiguousOwner, "parent")?.threadID == nil && label(ambiguousOwner, "agent-now", 2)?.folderPath == nil)
    try fm.removeItem(at: sessions.appendingPathComponent("rollout-alternate-case.jsonl"))
    try write("other-folder", session(rawID, #","cwd":"/work/other""#))
    let unclear = label(scanner.scan(root: home), "parent")!
    precondition(unclear.folderPath == nil && unclear.threadID == nil && unclear.projectID.isEmpty)
    print("PASS • account-scoped destinations, local-only metadata and distinct agents within a period")
    print("PASS • scoped chat labels, renamed and missing indexes, folder fallback, archives, forks and nested agents")
}
