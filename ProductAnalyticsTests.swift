import Foundation

@MainActor func productAnalyticsTests() {
    let suite = "test.productAnalytics." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var day = Date(timeIntervalSince1970: 1_800_000_000)
    var switches = [Bool]()
    var events = [(String, [String: String])]()
    var starts = 0
    func instance() -> ProductAnalytics {
        ProductAnalytics(defaults: defaults, clock: { day }, configure: {
            switches.append($0)
            return true
        }, send: { event, fields in
            if event == "cl_app_started" {
                precondition(fields.isEmpty)
                starts += 1
            } else {
                events.append((event, fields))
            }
        })
    }
    let key = "costLens.analytics.optIn.v1"
    let us = Locale.Region("US")
    let france = Locale.Region("FR")
    for code in ["DE", "FR", "GB", "CH", "NO", "IS", "LI", "CY", "UA", "RS", "RU", "VA",
                 "EU", "150", "GP", "IC", "RE"] {
        precondition(!ProductAnalytics.sharingDefault(for: Locale.Region(code)), code)
    }
    for code in ["US", "IN", "CA", "AU", "JP", "BR", "ZA", "ZZ"] {
        precondition(ProductAnalytics.sharingDefault(for: Locale.Region(code)), code)
    }
    precondition(ProductAnalytics.sharingDefault(for: nil))

    for (marker, value) in [("seenSetup", true as Any), ("online", false), ("renewal", 15)] {
        defaults.set(value, forKey: marker)
        let legacy = instance()
        legacy.start(region: us)
        legacy.track(.modeSelected, mode: .google, entry: .onboarding)
        legacy.track(.engagement, mode: .local)
        legacy.track(.paired, mode: .code)
        precondition(!legacy.enabled && events.isEmpty && switches.isEmpty && starts == 0)
        precondition(defaults.object(forKey: key) as? Bool == false)
        defaults.removePersistentDomain(forName: suite)
    }
    let european = instance()
    european.start(region: france)
    european.track(.featureOpened, mode: .local, feature: .pricing)
    precondition(!european.enabled && events.isEmpty && switches.isEmpty && starts == 0)
    precondition(defaults.object(forKey: key) == nil)
    defaults.set(true, forKey: "seenSetup")
    let unknown = instance()
    unknown.start(region: nil)
    precondition(unknown.enabled && starts == 1 && switches == [true])
    precondition(defaults.object(forKey: key) == nil)
    let backInEurope = instance()
    backInEurope.start(region: france)
    precondition(!backInEurope.enabled && starts == 1 && switches == [true])
    defaults.removePersistentDomain(forName: suite)
    starts = 0
    switches.removeAll()

    let initial = instance()
    initial.start(region: us)
    precondition(initial.enabled && defaults.object(forKey: key) == nil)
    initial.start(region: us)
    initial.setConsent(true)
    precondition(defaults.bool(forKey: key))
    precondition(events.isEmpty && switches == [true] && starts == 1)
    initial.track(.connection, mode: .google, entry: .upgrade, outcome: .failed, reason: .offline)
    precondition(events[0].0 == "cl_connection")
    precondition(events[0].1 == ["sync_mode": "google", "entry_point": "upgrade",
                                "outcome": "failed", "reason_group": "offline"])
    initial.track(.featureOpened, mode: .local)
    initial.track(.featureOpened, mode: .local, reason: .invalid, feature: .chatText)
    precondition(events.count == 2 && events[1].1 == ["sync_mode": "local", "feature_name": "chat_text"])
    for _ in 0..<75 {
        initial.track(.engagement, mode: .local)
        initial.track(.sync, mode: .code, entry: .background, outcome: .success)
    }
    precondition(events.count == 4)
    defaults.set(true, forKey: "seenSetup")
    let restored = instance()
    restored.start(region: france)
    defaults.removeObject(forKey: "seenSetup")
    restored.track(.sync, mode: .code, entry: .background, outcome: .success)
    precondition(switches == [true, true] && events.count == 4 && starts == 2)
    restored.track(.sync, mode: .code, entry: .background, outcome: .failed, reason: .offline)
    restored.track(.sync, mode: .google, entry: .background, outcome: .success)
    day.addTimeInterval(86400)
    restored.track(.engagement, mode: .local)
    precondition(events.count == 7)
    restored.track(.paired, mode: .local)
    restored.track(.paired, mode: .code)
    restored.track(.paired, mode: .code)
    restored.track(.paired, mode: .google)
    day.addTimeInterval(86400)
    let restarted = instance()
    restarted.start()
    restarted.track(.paired, mode: .code)
    restarted.track(.paired, mode: .google)
    precondition(events.count == 9 && events[7].0 == "cl_multi_mac")
    precondition(events[7].1 == ["sync_mode": "code"] && events[8].1 == ["sync_mode": "google"])

    restarted.setConsent(false)
    restarted.track(.connection, mode: .google, outcome: .success)
    let after = instance()
    after.start(region: us)
    precondition(!after.enabled && switches == [true, true, true, false] && events.count == 9 && starts == 3)
    precondition(defaults.persistentDomain(forName: suite)?.count == 1)
    precondition(defaults.object(forKey: key) as? Bool == false)
    after.setConsent(true)
    after.track(.paired, mode: .google)
    precondition(events.count == 10 && events[9].0 == "cl_multi_mac" && starts == 4)
    after.setConsent(false)
    let invalid = ProductAnalytics(defaults: defaults, configure: { _ in false },
                                   send: { _, _ in preconditionFailure("Invalid analytics configuration") })
    invalid.setConsent(true)
    invalid.track(.modeSelected, mode: .local)
    precondition(!invalid.enabled && invalid.unavailable)

    let labels = ProductAnalytics.Event.allCases.map(\.rawValue)
    precondition(Set(labels) == ["cl_mode_selected", "cl_connection", "cl_sync",
                                 "cl_plan_setup", "cl_feature_opened", "cl_engagement", "cl_multi_mac"])
    precondition(ProductAnalytics.Reason(rawValue: "private@example.invalid") == nil)
    precondition(ProductAnalytics.Feature(rawValue: "https://example.invalid") == nil)
    precondition(ProductAnalytics.Mode(rawValue: "device-id") == nil)
    print("PASS • offline regional defaults, unknown region, saved choices, legacy preferences and event limits")
}
