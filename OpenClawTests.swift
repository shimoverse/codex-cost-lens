import Foundation

@MainActor func openClawTests() async throws {
    let pair = UUID()
    for args in [[], ["--share-openclaw"], ["--track-openclaw"], ["--track-openclaw", "--share-openclaw"]] {
        var launch = OpenClawLaunch(arguments: args, paired: pair)
        precondition(launch.track == args.contains("--track-openclaw"))
        precondition(launch.consumeSharing(active: pair, enabled: true) == (args.count == 2))
        precondition(!launch.consumeSharing(active: pair, enabled: true))
        var changed = OpenClawLaunch(arguments: args, paired: pair)
        precondition(!changed.consumeSharing(active: UUID(), enabled: true))
        var off = OpenClawLaunch(arguments: args, paired: pair)
        precondition(!off.consumeSharing(active: pair, enabled: false))
    }
    var calendar = Calendar.billing
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 19))!
    let day = calendar.startOfDay(for: now)
    let label = "2026-11-01"
    let standard = #"{"provider":"openai","model":"gpt-5.6-luna","count":2,"totals":{"input":300000,"cacheRead":300,"cacheWrite":100,"output":100,"totalTokens":300500}}"#
    let viaCodex = standard.replacingOccurrences(of: #""openai""#, with: #""openai-codex""#)
    let fallback = standard.replacingOccurrences(of: #""openai""#, with: #""openrouter""#)
    let other = standard.replacingOccurrences(of: "gpt-5.6-luna", with: "unknown")
    func report(_ date: String, _ group: String, channel: String = "telegram") -> Data {
        Data("""
        {"startDate":"\(date)","endDate":"\(date)","cacheStatus":{"status":"fresh"},"sessions":[
        {"channel":"\(channel)","agentId":"test-agent","sessionId":"one","label":"private-name","includedSessionIds":["one","old"],
         "modelProvider":"openrouter","usage":{"modelUsage":[\(group),\(fallback),\(other)]}},
        {"channel":"telegram","agentId":"another","sessionId":"one","modelProvider":"openai","usage":{"modelUsage":[\(fallback)]}},
        {"channel":"webchat","agentId":"test-agent","sessionId":"three","usage":{"modelUsage":[\(standard)]}}]}
        """.utf8)
    }
    var history = OpenClawHistory()
    precondition(history.next(at: now, calendar: calendar, force: false) == day)
    for group in [standard, viaCodex, standard] {
        try history.apply(report(label, group), day: day, calendar: calendar, now: now)
        precondition(history.days.count == 1 && history.days[0].tokens == 300500)
        // The aggregate crosses 272K. Do not infer a long request.
        precondition(abs(history.days[0].cost - 0.060151) < 1e-12)
    }
    let saved = try JSONEncoder().encode(history)
    let serialized = String(decoding: saved, as: UTF8.self)
    for value in ["private-name","test-agent","\"one\"","openrouter","gpt-5.6","sessionId","provider","agentId"] {
        precondition(!serialized.contains(value))
    }
    let template = String(decoding: report(label, standard), as: UTF8.self)
    for (key, value) in [("fresh","refreshing"),("fresh","partial"),("fresh","stale"),(label,"2026-12-31"),
                          ("300500","300501"), ("300000","-1"), ("300000","10000000000000000000"),
                          ("\"cacheRead\":300,",""), ("\"another\"","\"test-agent\""),
                          ("\"usage\":","\"usage\":null,\"ignored\":"),
                          ("\"sessions\":","\"sessions\":null,\"ignored\":")] {
        let bad = Data(template.replacingOccurrences(of: key, with: value).utf8)
        do {
            try history.apply(bad, day: day, calendar: calendar, now: now)
            preconditionFailure("Accepted incomplete sample: \(key)")
        } catch { precondition(history.days.first?.tokens == 300500) }
    }

    let tomorrow = calendar.date(byAdding: .day, value: 1, to: day)!
    let next = calendar.date(byAdding: .day, value: 1, to: now)!
    precondition(tomorrow.timeIntervalSince(day) == 25*3600)
    precondition(history.next(at: next, calendar: calendar, force: false) == tomorrow)
    try history.apply(report("2026-11-02", standard, channel: "discord"), day: tomorrow, calendar: calendar, now: next)
    precondition(history.next(at: next, calendar: calendar, force: false) == day)
    precondition(history.days.count == 1)
    try history.apply(report(label, standard), day: day, calendar: calendar, now: next)
    precondition(history.next(at: next, calendar: calendar, force: false)! < day)
    let view = Snapshot(date: next, openClaw: history.days)
    let windows = view.windows(1, calendar: calendar)
    precondition(windows.allSatisfy { $0.total == 0 && $0.requests == 0 && $0.hermesRequests == 0 })
    precondition(OpenClawDay.grouped(view.openClaw, in: windows[5]).isEmpty)
    precondition(OpenClawDay.grouped(view.openClaw + view.openClaw, in: windows[4]).first?.tokens == 601000)
    try history.apply(report(label, fallback), day: day, calendar: calendar, now: next)
    precondition(history.days.isEmpty)
    for _ in 0..<28 {
        let past = history.next(at: next, calendar: calendar, force: false)!
        try history.apply(report(OpenClawDay.label(past, calendar: calendar), standard),
                          day: past, calendar: calendar, now: next)
    }
    precondition(history.checkedDays == 30 && history.next(at: next, calendar: calendar, force: false) == nil)
    precondition(history.next(at: next.addingTimeInterval(300), calendar: calendar, force: false) == tomorrow)
    precondition(history.next(at: next, calendar: calendar, force: true) == tomorrow)

    let suite = "test.openclaw." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let tracker = OpenClawTracker(load: true, defaults: defaults) { date, _, _ in
        report(date, standard)
    }
    tracker.refresh(calendar: calendar, force: true)
    precondition(!tracker.enabled && !tracker.reading && defaults.persistentDomain(forName: suite)?.isEmpty != false)
    tracker.setEnabled(true, calendar: calendar)
    for _ in 0..<100 where tracker.reading { try await Task.sleep(nanoseconds: 10_000_000) }
    precondition(tracker.enabled && tracker.history.days.first?.tokens == 300500)
    let restored = OpenClawTracker(load: true, defaults: defaults) { _,_,_ in throw OpenClawGateway.Failure.missingCLI }
    precondition(restored.enabled && restored.history.days == tracker.history.days)
    restored.refresh(calendar: calendar, force: true)
    for _ in 0..<100 where restored.reading { try await Task.sleep(nanoseconds: 10_000_000) }
    precondition(restored.notice != nil && restored.history.days == tracker.history.days)
    var responses = [Data(template.replacingOccurrences(of: "fresh", with: "refreshing").utf8),
                     Data(template.replacingOccurrences(of: "{\"startDate\"", with: "{\"updatedAt\":1,\"startDate\"").utf8)]
    let warming = OpenClawTracker(load: true, defaults: defaults, delays: [0.01, 0.01]) { date, _, _ in
        if !responses.isEmpty {
            return Data(String(decoding: responses.removeFirst(), as: UTF8.self).replacingOccurrences(of: label, with: date).utf8)
        }
        return report(date, fallback)
    }
    warming.refresh(calendar: calendar, force: true)
    for _ in 0..<100 where warming.reading { try await Task.sleep(nanoseconds: 10_000_000) }
    precondition(warming.notice == nil && warming.history.days.isEmpty && warming.history.checkedDays == 1)
    tracker.refresh(calendar: calendar, force: true)
    tracker.setEnabled(false, calendar: calendar)
    try await Task.sleep(nanoseconds: 100_000_000)
    precondition(!tracker.enabled && tracker.history.days.isEmpty && defaults.persistentDomain(forName: suite)?.isEmpty != false)
    print("PASS • OpenClaw Telegram reports, model pricing, privacy, caching, opt-out, DST and no overlap with Codex")
}
