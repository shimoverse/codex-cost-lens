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
}
