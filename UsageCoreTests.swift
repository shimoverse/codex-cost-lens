import Foundation

func usageCoreTests(_ root: URL) throws {
    let fm = FileManager.default
    let dir = root.appendingPathComponent("coverage-\(UUID().uuidString)")
    let sessions = dir.appendingPathComponent("sessions")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let scope = syncScope("person", "team")!
    let date = Date().addingTimeInterval(-15)
    let stamp = ISO8601DateFormatter().string(from: date)
    func row(_ type: String, _ payload: String) -> String {
        #"{"timestamp":"\#(stamp)","type":"\#(type)","payload":{\#(payload)}}"# + "\n"
    }
    let session = row("session_meta", #""model_provider":"openai","creator_user_id":"person","creator_account_id":"team""#)
    let context = row("turn_context", #""turn_id":"turn","model":"gpt-6.3-astra","effort":"high","service_tier":"fast""#)
    func request(_ n: Int, _ details: String) -> String {
        row("event_msg", """
        "type":"token_count",\(details)"info":{"total_token_usage":{"input_tokens":\(10000*n),"output_tokens":\(750*n)},
        "last_token_usage":{"input_tokens":10000,"cached_input_tokens":6000,"cache_write_input_tokens":1000,"output_tokens":750,"reasoning_output_tokens":550}}
        """.replacingOccurrences(of: "\n", with: ""))
    }
    func tool(_ fields: String) -> String { row("response_item", fields) }
    func expect(_ actual: Double?, _ expected: Double) {
        guard let actual else { preconditionFailure("Expected a price") }
        precondition(abs(actual - expected) < 1e-10, "Expected \(expected), got \(actual)")
    }
    precondition(Set(fastPrices.keys) == Set(prices.keys))
    let model = "gpt-6.3-astra"
    for (input, expected) in [(272_000, 1.476), (272_001, 2.872032)] {
        let counts = Counts(input_tokens: input, cached_input_tokens: 200_000, cache_write_input_tokens: 1000,
                            output_tokens: 2000, total_tokens: input + 2000)
        expect(counts.bill(model, speed: .fast)?.total, expected)
    }

    let fast = #""response":{"service_tier":"fast"},"#
    let downgraded = #""service_tier":"fast","response":{"service_tier":"default"},"#
    let calls = [
        request(1, #""service_tier":"fast","fast":true,"#),
        request(2, fast),
        request(3, downgraded),
        request(4, #""served_service_tier":"priority","#),
        request(5, fast), request(5, downgraded), request(5, fast),
        request(6, #""response":{"service_tier":true},"#),
        request(7, #""served_service_tier":"ultrafast","#),
        request(8, #""served_service_tier":"fast","response":{"service_tier":"default"},"#)
    ].joined()
    let web = tool(#""type":"web_search_call","id":"private","status":"completed","action":{"type":"search","queries":["one","two"]}"#)
    let image = tool(#""type":"image_generation_call","id":"private","status":"completed","action":"generate","result":"\#(String(repeating: "x", count: 1_100_000))""#)
    let excluded = [
        web.replacingOccurrences(of: "private", with: ""),
        web.replacingOccurrences(of: "private", with: "   "),
        web.replacingOccurrences(of: "private", with: "a").replacingOccurrences(of: #""search""#, with: #""open_page""#),
        web.replacingOccurrences(of: "private", with: "b").replacingOccurrences(of: #""search""#, with: #""find_in_page""#),
        web.replacingOccurrences(of: "private", with: "c").replacingOccurrences(of: "completed", with: "failed"),
        tool(#""type":"image_generation_call","id":"d","status":"in_progress""#),
        tool(#""type":"message","content":[{"type":"input_image"}]"#),
        tool(#""type":"function_call","name":"web_search","id":"e","status":"completed""#),
        row("event_msg", #""type":"web_search_call","id":"f","status":"completed","action":{"type":"search"}"#),
        session.replacingOccurrences(of: "openai", with: "other"),
        web.replacingOccurrences(of: "private", with: "other")
    ].joined()
    let router = session.replacingOccurrences(of: "openai", with: "openrouter")
    let routedTurn = context.replacingOccurrences(of: "\"turn_id\"", with: "\"provider\":\"OpenRouter\",\"turn_id\"")
    let ignored = router + context + request(1, "") + session + routedTurn + request(1, "") + context +
        request(2, #""model_provider":"openrouter","#)
    let original = ignored + session + context + calls + web + web + image + excluded
    try Data(original.utf8).write(to: sessions.appendingPathComponent("rollout-main.jsonl"))
    let scan = Scanner()
    let initial = scan.scan(root: dir)
    precondition(initial.issues == 0 && initial.tools.count == 2 && initial.events.count == 8)
    precondition(initial.tools.allSatisfy { $0.owner == scope && $0.identity.count == 64 && !$0.identity.contains("private") })
    var mixed = initial
    var other = initial.events[0]
    let otherScope = syncScope("person", "another")!
    other.owner = otherScope
    mixed.events.append(other)
    mixed.tools.append(ToolEvent(date: date, kind: .search, identity: digest("other"), owner: otherScope))
    precondition(mixed.localView(online: true, scope: scope).events == initial.events)
    precondition(mixed.localView(online: true, scope: scope).tools == initial.tools)
    precondition(mixed.localView(online: true, scope: otherScope).events == [other])
    precondition(mixed.localView(online: true, scope: otherScope).tools.count == 1)
    precondition(mixed.localView(online: true, scope: nil).events.isEmpty)
    precondition(mixed.localView(online: false, scope: nil).events == mixed.events)
    precondition(initial.events.map(\.speed) == [.unknown, .fast, .standard, .fast, .conflict, .conflict, .conflict, .conflict])
    let period = initial.windows(1)[4]
    precondition(period.confirmedFast == 2 && period.searchCount == 1 && period.imageCount == 1)
    expect(period.standardTotal, 0.5312)
    expect(period.fastTotal, 1.0624)
    expect(period.total, 0.664)
    expect(period.bills[model]?.total, 0.3984)
    expect(period.bills[model + " · Fast"]?.total, 0.2656)
    expect(period.efforts[.high]?.reasoningCost, 0.22)
    expect(period.dailyCosts.reduce(0) { $0 + ($1.models[model] ?? 0) }, period.total)
    precondition(period.prompts == 0 && period.replies == 0)
    precondition(Snapshot(date: date, tools: initial.tools).windows(1)[1].imageCount == 0)

    // One archived copy enriches an unknown tier and contradicts a Fast tier.
    // Both copies must produce one bill and one tool count per ID.
    let copy = session + context + request(1, fast) + request(2, downgraded) + web + image
    try Data(copy.utf8).write(to: sessions.appendingPathComponent("rollout-copy.jsonl"))
    let merged = scan.scan(root: dir)
    precondition(merged.tools == initial.tools && merged.events.count == 8)
    precondition(merged.events[0].speed == .fast && merged.events[1].speed == .conflict)
    expect(merged.windows(1)[4].total, period.total)
    print("PASS • Fast prices, served tier, downgrades, conflicts, hosted searches, large images and replay")
    try testMessageCounts(root)
}

private func testMessageCounts(_ root: URL) throws {
    let home = root.appendingPathComponent("messages-\(UUID().uuidString)")
    let sessions = home.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let boundary = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date()))!
    let format = ISO8601DateFormatter()
    let scope = syncScope("person", "team")!
    let other = syncScope("person", "other")!
    func write(_ name: String, _ data: String) throws {
        try Data(data.utf8).write(to: sessions.appendingPathComponent("rollout-\(name).jsonl"))
    }
    func row(_ seconds: Double, _ payload: String, type: String = "event_msg") -> String {
        let stamp = format.string(from: boundary.addingTimeInterval(seconds))
        return #"{"timestamp":"\#(stamp)","type":"\#(type)","payload":{\#(payload)}}"# + "\n"
    }
    func session(_ id: String, _ extra: String = "") -> String {
        row(-50, #""id":"\#(id)","model_provider":"openai","creator_user_id":"person","creator_account_id":"team"\#(extra)"#, type: "session_meta")
    }
    func item(_ seconds: Double, _ id: String, _ type: String, _ phase: String = "") -> String {
        row(seconds, #""type":"item_completed","turn_id":"turn-b","item":{"type":"\#(type)","id":"\#(id)","phase":"\#(phase)","content":[{"text":"private-body"}]}"#)
    }
    let prompt = #""type":"user_message","message":"private-prompt""#
    let reply = #""type":"agent_message","phase":"final_answer","message":"private-answer""#
    let context = row(-40, #""model":"gpt-6.3-astra","turn_id":"turn-a""#, type: "turn_context")
    let original = session("root") + context + row(-10, prompt) + row(-9, prompt) + row(0, reply)
    let modern = item(5, "private-id", "UserMessage") + item(7, "result", "AgentMessage", "final_answer")
    let ignored = [
        row(1, #""type":"agent_message","phase":"commentary","message":"progress""#),
        row(2, #""type":"agent_message","message":"unknown phase""#),
        row(3, #""type":"message","role":"user","content":["copy"]"#, type: "response_item"),
        row(4, #""type":"user_message","message":null"#),
        row(5, #""type":"user_message","message":false"#),
        row(6, #""type":"user_message","message":{}"#),
        item(8, "part", "AgentMessage", "partial_answer"),
        item(9, "comment", "AgentMessage", "commentary"),
        item(10, "function", "FunctionCallOutput")
    ].joined()
    try write("root", original + modern + ignored)
    try write("copy", original + modern)
    // A migrated turn also appears in a legacy copy, with no shared item ID.
    let migrated = context.replacingOccurrences(of: "turn-a", with: "turn-b")
    try write("legacy", session("root") + migrated + row(5, prompt) + row(7, reply))
    try write("next", session("root") + modern.replacingOccurrences(of: "turn-b", with: "turn-c"))
    try write("fork", session("fork", #","forked_from_id":"root""#) + context +
              row(10, prompt) + row(11, prompt) + row(12, reply) + item(13, "private-id", "UserMessage") +
              item(14, "fresh", "UserMessage"))
    let agent = session("agent", #","source":{"subagent":{"thread_spawn":{"parent_thread_id":"root"}}},"forked_from_id":"root""#)
    try write("child", agent + original + item(15, "internal", "UserMessage"))
    try write("review", session("review", #","thread_source":"guardian_review""#) + item(16, "review", "UserMessage"))
    try write("invalid", session("invalid", #","thread_source":false"#) + item(16, "malformed", "UserMessage"))
    try write("router", session("router").replacingOccurrences(of: "openai", with: "openrouter") + modern +
              item(17, "routed", "UserMessage"))
    try write("other", session("other").replacingOccurrences(of: "team", with: "other") + modern)
    let scanner = Scanner()
    var source = scanner.scan(root: home)
    precondition(source.issues == 0 && source.messages.count == 10 && source.events.isEmpty)
    precondition(scanner.scan(root: home).messages.count == source.messages.count)
    source.messages.append(MessageEvent(date: source.date.addingTimeInterval(60), kind: .prompt, owner: scope))
    source.messages.append(MessageEvent(date: boundary, kind: .reply))
    precondition(source.localView(online: true, scope: nil).messages.isEmpty)
    precondition(source.localView(online: true, scope: other).messages.count == 2)
    let local = source.localView(online: true, scope: scope)
    let period = local.windows(1, calendar: calendar)[4]
    precondition(period.prompts == 5 && period.replies == 3 && period.active.isEmpty && !period.hasEstimate)
    let days = period.dailyCosts
    precondition(days[27].prompts == 2 && days[27].replies == 0)
    precondition(days[28].prompts == 3 && days[28].replies == 3 && days[28].date == boundary)
    precondition(days.allSatisfy { $0.models.isEmpty && $0.total == 0 && $0.requests == 0 })
    let host = UUID()
    let batch = try SyncBatch(source, device: host, scope: scope, includeHermes: false)
    let empty = try SyncBatch(Snapshot(date: source.date), device: host, scope: scope, includeHermes: false)
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let encoded = try encoder.encode(batch)
    let baseline = try encoder.encode(empty)
    precondition(encoded == baseline)
    let wire = try SyncBatch.combined([batch], now: source.date, weekly: nil)
    precondition(wire.messages.isEmpty)
    let combined = try SyncBatch.combined([batch], local: source, scope: scope, device: host)
    precondition(combined.messages.count == 8 && combined.messages.allSatisfy { $0.owner == scope })
    print("PASS • local prompts, final replies, midnight, forks, agents, account isolation and unchanged sync data")
}
