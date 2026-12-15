import Foundation

// These expected USD amounts are hand-calculated independently of the app's
// rate table. Reconcile them with the published Standard prices on each change.
func testPricing() throws {
    let astra = "gpt-6.3-astra", sol = "gpt-6.2-sol"
    func counts(_ input: Int, _ cached: Int?, _ writes: Int?, _ output: Int) -> Counts {
        Counts(input_tokens: input, cached_input_tokens: cached, cache_write_input_tokens: writes,
               output_tokens: output, total_tokens: input + output)
    }
    func expect(_ actual: Double?, _ expected: Double) {
        guard let actual else { preconditionFailure("Missing price for a supported request") }
        precondition(abs(actual - expected) < 1e-10, "Expected \(expected), got \(actual)")
    }

    // 10,000 input = 3,000 regular + 6,000 cache reads + 1,000 cache writes.
    // Astra: $0.024 + $0.0024 + $0.010 + $0.030 for 750 output tokens.
    let example = counts(10_000, 6_000, 1_000, 750)
    expect(example.estimate(astra), 0.0664)
    expect(example.estimate(sol), 0.0166)
    expect(counts(10_000, 10_000, 0, 0).estimate(astra), 0.004)
    expect(counts(10_000, 0, 10_000, 0).estimate(astra), 0.10)
    expect(counts(10_000, 0, nil, 0).estimate(astra), 0.08)
    expect(counts(0, 0, 0, 750).estimate(astra), 0.03)

    // Trigger the long-context tier using input alone, including cache reads.
    expect(counts(272_000, 200_000, 1_000, 2_000).estimate(astra), 0.738)
    expect(counts(272_001, 200_000, 1_000, 2_000).estimate(astra), 1.436016)
    for invalid in [counts(5, nil, 0, 1), counts(5, 4, 2, 1), counts(5, 6, 0, 1),
                    counts(5, -1, 0, 1), counts(5, 0, -1, 1), counts(5, 0, 0, -1)] {
        precondition(invalid.estimate(astra) == nil)
    }
    precondition(example.estimate("unpriced-model") == nil)
    precondition(Counts(input_tokens: 100, cached_input_tokens: 0, cache_write_input_tokens: nil,
                        output_tokens: 10, total_tokens: 99).normalized.estimate(astra) == nil)
    precondition(counts(100, nil, nil, 10).normalized.estimate(astra) == nil)
    let overflow = Counts(input_tokens: Int.max, cached_input_tokens: 0, cache_write_input_tokens: nil,
                          output_tokens: 1, total_tokens: nil).normalized
    precondition(overflow.total_tokens == nil && overflow.estimate(astra) == nil)

    // Read a real JSONL fixture through the native filter. One prompt can
    // generate multiple calls. A repeated status report adds no extra call.
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sessions = root.appendingPathComponent("sessions")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let now = Date()
    let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(-5))
    func context(_ turn: String, _ effort: String) -> String {
        #"{"timestamp":"\#(stamp)","type":"turn_context","payload":{"turn_id":"\#(turn)","model":"gpt-6.3-astra","effort":"\#(effort)"}}"#
    }
    func usage(_ n: Int, model: String = astra) -> String {
        // Reasoning tokens are a subset of the 750 output tokens.
        """
        {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"token_count","model":"\(model)","info":{
        "total_token_usage":{"input_tokens":\(n * 10000),"output_tokens":\(n * 750),"total_tokens":\(n * 10750)},
        "last_token_usage":{"input_tokens":10000,"cached_input_tokens":6000,"cache_write_input_tokens":1000,
        "output_tokens":750,"reasoning_output_tokens":550,"total_tokens":10750}}}}
        """.replacingOccurrences(of: "\n", with: "")
    }
    let lines = [context("one", "low"), usage(1), usage(1), usage(2),
                 context("two", "high"), usage(3), usage(4, model: sol), usage(5, model: "unpriced-model")]
    let file = sessions.appendingPathComponent("rollout-pricing.jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    let snapshot = Scanner().scan(root: root)
    let period = snapshot.windows(1)[4]
    precondition(snapshot.issues == 0 && snapshot.events.count == 5)
    precondition(period.requests == 4 && period.unknown == 1)
    expect(period.models[astra], 0.1992)
    expect(period.models[sol], 0.0166)
    expect(period.total, 0.2158)
    let bill = period.bills[astra]!
    precondition(bill.requests == 3 && bill.input.tokens == 9000 && bill.reads.tokens == 18000)
    precondition(bill.writes.tokens == 3000 && bill.output.tokens == 2250)
    expect(bill.total, 0.1992)
    expect(period.bills.values.reduce(0) { $0 + $1.total }, period.total)
    precondition(period.efforts.count == 2 && period.efforts[.low]?.requests == 2)
    expect(period.efforts[.low]?.total, 0.1328)
    expect(period.efforts[.low]?.reasoningCost, 0.044)
    expect(period.efforts[.high]?.total, 0.083)
    expect(period.efforts[.high]?.reasoningTokens, 1100)
    expect(period.efforts[.high]?.reasoningCost, 0.0275) // 550 each at $40 and $10 per million
    expect(period.efforts.values.reduce(0) { $0 + $1.total }, period.total)

    // Every label, including missing and unrecognized ones, leaves the same
    // long-context request at the same price. Reasoning uses the long output rate.
    let labels: [(String?, ReasoningEffort)] = [("none",.off), ("minimal",.minimal), ("low",.low),
        ("medium",.medium), ("high",.high), ("xhigh",.xhigh), ("extra-high",.xhigh),
        ("max",.max), ("unsupported",.unreported), (nil,.unreported)]
    for (name, level) in labels {
        precondition(ReasoningEffort(name) == level)
        var one = Period(from: now, to: now.addingTimeInterval(60))
        one.add(Event(date: now, model: astra, counts: counts(272_001, 200_000, 1_000, 2_000),
                      cumulative: 274_001, effort: level, reasoningTokens: 1000), calendar: .billing)
        expect(one.total, 1.436016)
        expect(one.efforts[level]?.total, one.total)
        expect(one.efforts[level]?.reasoningCost, 0.06)
    }

    // A new turn clears the previous label. A per-request override lasts one call.
    // Bad optional data never drops a valid bill or fabricates a zero reading.
    func detail(_ n: Int, _ raw: String) -> String {
        usage(n).replacingOccurrences(of: #""reasoning_output_tokens":550"#, with: raw)
    }
    let missing = context("b", "medium").replacingOccurrences(of: #","effort":"medium""#, with: "")
    let partial = [context("a", "xhigh"), usage(1), detail(2, #""reasoning_output_tokens":751"#),
        missing, detail(3, #""reasoning_output_tokens":"bad""#),
        detail(4, #""reasoning_output_tokens":0"#).replacingOccurrences(of: #""info":"#, with: #""reasoning_effort":"max","info":"#),
        detail(5, #""other":550"#), context("c", "unsupported"), detail(6, #""reasoning_output_tokens":-1"#)]
    try (partial.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    let coverage = Scanner().scan(root: root).windows(1)[4]
    precondition(coverage.requests == 6 && coverage.efforts[.xhigh]?.reported == 1)
    precondition(coverage.efforts[.max]?.reported == 1 && coverage.efforts[.max]?.reasoningTokens == 0)
    precondition(coverage.efforts[.unreported]?.requests == 3 && coverage.efforts[.unreported]?.reported == 0)
    expect(coverage.efforts[.xhigh]?.reasoningCost, 0.022)
    expect(coverage.total, 0.3984)
    let duplicate = sessions.appendingPathComponent("rollout-copy.jsonl")
    let copied = [context("a", "unknown"), detail(1, #""other":550"#)]
    try (copied.joined(separator: "\n") + "\n").write(to: duplicate, atomically: true, encoding: .utf8)
    let deduped = Scanner().scan(root: root).windows(1)[4]
    expect(deduped.total, coverage.total)
    expect(deduped.efforts[.xhigh]?.reasoningCost, 0.022)
    try fm.removeItem(at: duplicate)

    // A late token_count key, a replay with a new timestamp and a counter
    // jump. Only three known requests should contribute to this subtotal.
    let late = usage(1).replacingOccurrences(of: #""type":"token_count""#,
        with: #""padding":"\#(String(repeating:"a",count:300))","type":"token_count""#)
    let replay = usage(1).replacingOccurrences(of: stamp, with: ISO8601DateFormatter().string(from: now))
    try ([context("late","medium"), late, usage(2), replay, usage(5)].joined(separator: "\n") + "\n")
        .write(to: file, atomically: true, encoding: .utf8)
    let gaps = Scanner().scan(root: root)
    precondition(gaps.events.count == 3 && gaps.issues == 1)
    expect(gaps.windows(1)[4].total, 0.1992)

    // Ten individually sub-cent charges add up before display rounding.
    var tiny = Period(from: now, to: now.addingTimeInterval(60))
    for n in 1...10 {
        tiny.add(Event(date: now, model: astra, counts: counts(100, 0, 0, 0), cumulative: 100 * n),
                 calendar: .billing)
    }
    expect(tiny.total, 0.008)
    print("PASS • independent USD examples, cache reads and writes, long context, reasoning, replay and rounding")
}
