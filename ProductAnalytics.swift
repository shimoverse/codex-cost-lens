import SwiftUI
#if FIREBASE_ANALYTICS && !RENDER && !CLOUD_TEST
import FirebaseAnalytics
import FirebaseCore
#endif

// The dashboard counts installations with sharing enabled. A choice indicates intent,
// a connection succeeds only after a handshake or the first cloud exchange.
@MainActor final class ProductAnalytics: ObservableObject {
    enum Event: String, CaseIterable {
        case modeSelected = "cl_mode_selected", connection = "cl_connection", sync = "cl_sync"
        case planSetup = "cl_plan_setup", featureOpened = "cl_feature_opened", engagement = "cl_engagement"
        case paired = "cl_multi_mac"
    }
    enum Mode: String, CaseIterable { case google, code, local, icloud }
    enum Entry: String, CaseIterable { case onboarding, settings, upgrade, menu, background }
    enum Outcome: String, CaseIterable {
        case started, success, cancelled, failed, paused, resumed, deleted, skipped
        case signedOut = "signed_out"
    }
    enum Reason: String, CaseIterable {
        case account, offline, conflict, storage, expired, unavailable, invalid, other
    }
    enum Feature: String, CaseIterable {
        case menu, pricing, effort, comparison, sync, plan, hermes
        case accountActivity = "account_activity", chatText = "chat_text"
    }

    #if FIREBASE_ANALYTICS && !RENDER && !CLOUD_TEST
    static let shared = ProductAnalytics(defaults: .standard, configure: { allowed in
        if allowed {
            guard let options = FirebaseOptions.defaultOptions(),
                  options.bundleID == Bundle.main.bundleIdentifier else { return false }
            if FirebaseApp.app() == nil { FirebaseApp.configure(options: options) }
        } else {
            Analytics.setAnalyticsCollectionEnabled(false)
        }
        Analytics.setConsent([.analyticsStorage: allowed ? .granted : .denied,
                              .adStorage: .denied, .adUserData: .denied, .adPersonalization: .denied])
        if allowed { Analytics.setAnalyticsCollectionEnabled(true) }
        else { Analytics.resetAnalyticsData() }
        return true
    }, send: { Analytics.logEvent($0, parameters: $1) })
    #elseif FIREBASE_ANALYTICS && RENDER
    // Show the fresh-install checkbox in previews without storing or sending anything.
    static let shared: ProductAnalytics = {
        let preview = ProductAnalytics(defaults: nil, configure: { _ in true }, send: { _, _ in })
        preview.setConsent(sharingDefault(for: Locale.current.region))
        return preview
    }()
    #else
    // Source builds, screenshot previews and tests cannot reach the live SDK.
    static let shared = ProductAnalytics(defaults: nil, configure: { _ in false }, send: { _, _ in })
    #endif

    private static let consentKey = "costLens.analytics.optIn.v1"
    private static let regionalKey = "costLens.analytics.usesRegionalDefault.v1"
    private static let dailyKey = "costLens.analytics.daily.v1"
    private static let pairedKey = "costLens.analytics.paired.v1"
    private let defaults: UserDefaults?
    private let configure: (Bool) -> Bool
    private let send: (String, [String: String]) -> Void
    private let clock: () -> Date
    @Published private(set) var enabled = false
    @Published private(set) var unavailable = false

    init(defaults: UserDefaults?, clock: @escaping () -> Date = Date.init,
         configure: @escaping (Bool) -> Bool, send: @escaping (String, [String: String]) -> Void) {
        self.defaults = defaults
        self.clock = clock
        self.configure = configure
        self.send = send
    }

    // Use the Mac's Region preference locally. It can differ from physical location.
    static func sharingDefault(for region: Locale.Region?) -> Bool {
        guard let region else { return true }
        // UN M49 150 is Europe. Include EU members outside that grouping (Cyprus)
        // and separately coded EU territories in the same opt-in policy.
        if region.continent?.identifier == "150" || Locale.Region("EU").subRegions.contains(region) {
            return false
        }
        switch region.identifier.uppercased() {
        case "150", "EU", "EZ", "EA", "IC", "GF", "GP", "MF", "MQ", "RE", "YT": return false
        default: return true
        }
    }

    func start(region: Locale.Region? = Locale.current.region) {
        guard let defaults else { return }
        if let saved = defaults.object(forKey: Self.consentKey) as? Bool {
            applySharing(saved)
            return
        }
        if !defaults.bool(forKey: Self.regionalKey) {
            // Older releases removed the key on opt-out. Keep configured Macs off.
            if defaults.bool(forKey: "seenSetup") || defaults.object(forKey: "online") != nil ||
                defaults.object(forKey: "renewal") != nil {
                defaults.set(false, forKey: Self.consentKey)
                return
            }
            // Don't record a default as an explicit choice. Recheck at next launch.
            defaults.set(true, forKey: Self.regionalKey)
        }
        applySharing(Self.sharingDefault(for: region))
    }

    func setConsent(_ allowed: Bool) {
        applySharing(allowed)
        guard enabled == allowed else { return }
        defaults?.set(allowed, forKey: Self.consentKey)
        defaults?.removeObject(forKey: Self.regionalKey)
    }

    private func applySharing(_ allowed: Bool) {
        guard allowed != enabled else { return }
        if allowed {
            guard configure(true) else { unavailable = true; return }
            unavailable = false
            enabled = true
            // Covers startup and enabling sharing during a running session.
            send("cl_app_started", [:])
        } else {
            enabled = false
            defaults?.removeObject(forKey: Self.dailyKey)
            defaults?.removeObject(forKey: Self.pairedKey)
            _ = configure(false)
        }
    }

    // Deliberately no arbitrary strings, numbers, account IDs or error objects.
    func track(_ event: Event, mode: Mode, entry: Entry? = nil, outcome: Outcome? = nil,
               reason: Reason? = nil, feature: Feature? = nil) {
        guard enabled else { return }
        var fields = ["sync_mode": mode.rawValue]
        fields["entry_point"] = entry?.rawValue
        fields["outcome"] = outcome?.rawValue
        if outcome == .failed { fields["reason_group"] = reason?.rawValue }
        if event == .featureOpened {
            guard let feature else { return }
            fields["feature_name"] = feature.rawValue
        }
        if event == .paired {
            guard mode != .local else { return }
            var observed = defaults?.stringArray(forKey: Self.pairedKey) ?? []
            guard !observed.contains(mode.rawValue) else { return }
            observed.append(mode.rawValue)
            defaults?.set(observed, forKey: Self.pairedKey)
        }

        // A frequent timer must not dominate the signal. Count an active day
        // and each background outcome once per mode and UTC day on this Mac.
        if event == .engagement || (event == .sync && entry == .background) {
            let day = Int(clock().timeIntervalSince1970 / 86400)
            let key = event.rawValue + "." + mode.rawValue + "." + (outcome?.rawValue ?? "")
            var days = defaults?.dictionary(forKey: Self.dailyKey) as? [String: Int] ?? [:]
            if days[key] == day { return }
            days[key] = day
            defaults?.set(days, forKey: Self.dailyKey)
        }
        send(event.rawValue, fields)
    }
}

@MainActor struct AnalyticsConsent: View {
    @ObservedObject private var analytics = ProductAnalytics.shared

    var body: some View {
        #if FIREBASE_ANALYTICS
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Share app usage", isOn: Binding(get: { analytics.enabled }, set: { analytics.setConsent($0) }))
            Text("Google Analytics receives feature use, sync results, device details, approximate region and a random app ID. Chats, costs and account names stay out of analytics.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if analytics.unavailable {
                Text("Analytics is unavailable. Sharing is off.").font(.caption)
            }
        }
        #else
        EmptyView()
        #endif
    }
}
