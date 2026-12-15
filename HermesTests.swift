import Foundation

func testHermes(_ directory: URL) throws {
    let root = directory.appendingPathComponent("Hermes")
    assert(Hermes.scan(root: root).isEmpty)
    let fixture = Process()
    fixture.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    fixture.arguments = ["python3", "-B", "hermes/test_plugin.py", root.path]
    try fixture.run()
    fixture.waitUntilExit()
    assert(fixture.terminationStatus == 0)

    // A partial line, impossible counts and a symbolic link must be harmless.
    let bad = root.appendingPathComponent("usage-2000-01-01.jsonl")
    let current = Date().timeIntervalSince1970
    let row = """
    {"id":"\(String(repeating: "a", count: 64))","ended":\(current),"model":"gpt-6.3-astra","prompt":10,"cached":11,"writes":0,"output":1}
    """
    try (row + "\n{").write(to: bad, atomically: true, encoding: .utf8)
    let other = directory.appendingPathComponent("unrelated")
    try row.replacingOccurrences(of: "11,", with: "1,").write(to: other, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("usage-2000-01-02.jsonl"),
                                                withDestinationURL: other)
    let events = Hermes.scan(root: root)
    assert(events.count == 9 && events.allSatisfy { $0.hermes && $0.identity.count == 64 })
    assert(Set(events.map(\.identity)).count == 9)
    assert(events.map(\.speed) == [.unknown, .standard, .unknown, .fast, .fast, .unknown, .unknown, .fast, .conflict])
    assert(events[0].counts.input_tokens == 1000 && events[0].counts.cached_input_tokens == 300)
    assert(abs(events[0].counts.estimate(events[0].model)! - 0.00992) < 0.000001)
    assert(events[0].effort == .high && events[0].validReasoning == 10)
    assert(events[1].effort == .unreported && events[1].validReasoning == nil)
    let period = Snapshot(events: events).windows(1)[4]
    assert(abs(period.efforts[.high]!.reasoningCost - 0.0004) < 0.000001)
    assert(period.confirmedFast == 3 && period.requests == 8)
    assert(abs(period.total - (5 * 0.00992 + 3 * 0.01984)) < 0.000001)
    assert(events[2].model == "unknown")
    print("PASS • Hermes observer, served speed, cache accounting, replay, routing and privacy")
}
