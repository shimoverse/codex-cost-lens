import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

private extension View {
    func fullValue(_ value: String) -> some View {
        help(value).accessibilityLabel(value)
    }
}

func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
func days(_ n: Int) -> String { "\(n) active " + (n == 1 ? "day" : "days") }
let accent = Color(nsColor: NSColor(name: nil) { appearance in
    if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
        return NSColor(srgbRed: 0.50, green: 0.73, blue: 1.00, alpha: 1)
    }
    return NSColor(srgbRed: 0.07, green: 0.34, blue: 0.78, alpha: 1)
})

// Keep recurring destinations recognizable across the menu, setup and dashboard.
enum LensSymbol {
    static let messages = "bubble.left.and.bubble.right"
    static let resetHistory = "calendar.badge.clock"
    static let pairingCode = "number.square"
    static let cloudSync = "cloud"
    static let externalLink = "arrow.up.right.square"
}

struct ExternalLink: View {
    private let title: String
    private let destination: URL

    init(_ title: String, destination: URL) {
        self.title = title
        self.destination = destination
    }

    var body: some View {
        Link(destination: destination) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: LensSymbol.externalLink).accessibilityHidden(true)
            }
        }
    }
}

struct CostLensTitle: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: scheme == .dark ? CostLensMark.darkTitle : CostLensMark.lightTitle)
                .accessibilityHidden(true)
            Text("ChatGPT Cost Lens").font(.system(size: 15, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.85)
        }
    }
}

private final class RebuildGate: @unchecked Sendable {
    private let lock = NSLock()
    private var latest = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        latest += 1
        return latest
    }

    func isCurrent(_ ticket: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return ticket == latest
    }
}

@MainActor final class Meter: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var periods: [Period] = []
    @Published var dashboardPeriod: MenuPeriod?
    @Published var dashboardPage: DashboardPage = .daily
    @Published var plan: Plan?
    @Published var loading = false
    @Published var checking = false
    @Published var account: AccountStatus?
    @Published private var resetHistory: ResetHistory?
    @Published var activity: AccountActivity?
    @Published private(set) var checkingActivity = false
    private var lastActivityCheck = Date.distantPast
    private var activityRequest = 0
    private let dailyHistory = ActivityHistory()
    @Published var readFailed = false
    @Published var online: Bool
    let sync: LocalSync
    let openClaw: OpenClawTracker
    let cloud: CloudSync
    let iCloud: ICloudSync
    weak var syncWindow: NSWindow?
    private var previousPairing = false
    private var agentLaunch = OpenClawLaunch()
    private var accountExpiry: Timer?
    private var requestCloudRefresh = false
    var mode: ProductAnalytics.Mode { cloud.committed ? .google : iCloud.enabled ? .icloud : sync.state == nil ? .local : .code }
    var billingCalendar: Calendar { cloud.calendar ?? iCloud.calendar ?? linked?.calendar ?? .billing }
    var agentCalendar: Calendar {
        // The saved group zone is available before the first account check.
        var calendar = Calendar.billing
        if cloud.committed { calendar.timeZone = cloud.savedTimeZone ?? .current }
        else if let shared = iCloud.calendar { calendar = shared }
        else if let group = sync.state { calendar = group.calendar }
        return calendar
    }
    var canEditPlan: Bool {
        if cloud.committed { return cloud.matched && cloud.signedIn && !cloud.busy }
        if iCloud.enabled { return online && account?.fresh(Date()) == true && iCloud.matches(account?.syncID) }
        return sync.state?.hosting != false
    }
    private var localSnapshot: Snapshot?
    private var localPlan: Plan?
    private var atReset: Timer?
    private let scanner = Scanner()
    private let queue = DispatchQueue(label: "local.costlens.scan", qos: .utility)
    private let rebuildQueue = DispatchQueue(label: "local.costlens.rebuild", qos: .utility)
    private let rebuildGate = RebuildGate()
    private struct PresentationSignature: Equatable {
        let contentID: UUID
        let openClaw: [OpenClawDay]
        let day: Date
        let online: Bool
        let freshScope: String?
        let activeScope: String?
        let plan: Plan?
        let timeZone: String
        let activityScope: String?
        let activityChecked: Date?
        let verifiedSync: Bool
    }
    private var lastPresentation: PresentationSignature?
    private var rebuildInFlight = false
    private var timer: Timer?
    private var generation = 0

    init(start: Bool = true) {
        openClaw = OpenClawTracker(load: start)
        cloud = CloudSync(load: start)
        sync = LocalSync(load: start && !cloud.committed)
        localPlan = start && !cloud.committed ? Plan.load() : nil
        iCloud = ICloudSync(load: start && !cloud.committed && sync.state == nil && sync.notice == nil,
                            existing: localPlan != nil)
        plan = localPlan
        online = start && ((UserDefaults.standard.object(forKey: "online") as? Bool) ?? iCloud.enabled)
        if start {
            if cloud.committed { try? sync.retire() }
            openClaw.changed = { [weak self] in
                guard let self else { return }
                self.localSnapshot?.openClaw = self.openClaw.history.days
                self.updateSync()
            }
            previousPairing = sync.state != nil
            sync.changed = { [weak self] in
                guard let self, !self.cloud.committed else { return }
                if !self.previousPairing && self.sync.state != nil {
                    UserDefaults.standard.set(true, forKey: "seenSetup")
                }
                self.previousPairing = self.sync.state != nil
                self.presentTotals()
            }
            cloud.changed = { [weak self] in self?.presentTotals() }
            iCloud.changed = { [weak self] in self?.presentTotals() }
            cloud.migrated = { [weak self] in
                guard let self else { return }
                self.localPlan = nil
                UserDefaults.standard.set(true, forKey: "seenSetup")
                try self.sync.retire()
            }
            agentLaunch = OpenClawLaunch(arguments: CommandLine.arguments, paired: sync.state?.id)
            if agentLaunch.track { openClaw.setEnabled(true, calendar: agentCalendar) }
            reload()
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.reload(force: false) }
            }
            timer?.tolerance = 5
        }
    }

    func configure(_ value: Plan?, live: Bool) {
        if let value {
            if cloud.committed { cloud.editPlan(value) }
            else if iCloud.enabled {
                guard canEditPlan else { return }
                iCloud.edit(value, scope: account?.syncID, zone: billingCalendar.timeZone.identifier)
            } else { value.save(); localPlan = value }
        }
        online = live
        UserDefaults.standard.set(live, forKey: "online")
        UserDefaults.standard.set(true, forKey: "seenSetup")
        generation += 1
        clearActivity()
        checking = false
        readFailed = false
        if !live { dailyHistory.clear(); account = nil; resetHistory = nil; atReset?.invalidate() }
        updateSync()
        reload()
    }

    var linked: SyncState? { cloud.committed || sync.combined == nil ? nil : sync.active }

    func setICloud(_ enabled: Bool) {
        guard !cloud.committed, !cloud.authorizing, sync.state == nil, !sync.pending else { return }
        if enabled {
            guard online || UserDefaults.standard.object(forKey: "online") == nil else { return }
            iCloud.start(seed: localPlan, account: account)
            guard iCloud.enabled else { return }
            online = true
        } else {
            iCloud.stop()
        }
        UserDefaults.standard.set(online, forKey: "online")
        updateSync()
        reload()
    }

    func startGoogle(entry: ProductAnalytics.Entry, restart: Bool = false) {
        guard let syncWindow, !sync.pending, !iCloud.enabled else { return }
        cloud.signIn(window: syncWindow, plan: plan, zone: billingCalendar.timeZone.identifier,
                     owner: sync.state?.owner, entry: entry, restart: restart) {
            await Task.detached(priority: .userInitiated) { try? AccountReader.read().syncID }.value
        }
    }

    func cancelGoogle() { cloud.cancelSignIn() }
    func syncGoogle() { reload() }
    func setGoogleHermes(_ enabled: Bool) { cloud.setHermes(enabled) }
    func signOutGoogle() { cloud.signOut() }
    func pauseGoogle(_ value: Bool) { cloud.pause(value) }
    func deleteGoogle() { cloud.delete() }


    private func updateSync() {
        let active = online && account?.fresh(Date()) == true ? account : nil
        if iCloud.enabled {
            if active == nil || (!checking && !loading) {
                iCloud.observe(account: active, local: localSnapshot, force: requestCloudRefresh)
                requestCloudRefresh = false
            } else if !checking {
                iCloud.observe(account: active, local: nil)
            }
            presentTotals()
            return
        }
        if !cloud.committed {
            sync.update(scope: active?.syncID, snapshot: localSnapshot, plan: localPlan,
                        checked: active?.checked ?? .distantPast)
            if !checking, localSnapshot != nil,
               agentLaunch.consumeSharing(active: sync.active?.id, enabled: openClaw.enabled) {
                sync.includeOpenClaw(true)
            }
        }
        let refresh = requestCloudRefresh && !checking && !loading
        if refresh { requestCloudRefresh = false }
        cloud.observe(account: active, local: localSnapshot, force: refresh)
        presentTotals()
    }

    private func presentTotals() {
        let now = Date()
        let fresh = account?.fresh(now) == true ? account?.syncID : nil
        let premerged: Snapshot?
        let rawLocal: Snapshot?
        let nextPlan: Plan?
        if cloud.committed {
            if cloud.matched, cloud.signedIn, !cloud.paused, let combined = cloud.combined {
                premerged = combined; rawLocal = nil
            } else {
                premerged = nil; rawLocal = localSnapshot
            }
            nextPlan = cloud.plan
        } else if iCloud.enabled {
            let matched = online && iCloud.matches(fresh)
            if matched, let shared = iCloud.result?.snapshot {
                premerged = shared; rawLocal = nil
            } else {
                premerged = nil; rawLocal = localSnapshot
            }
            nextPlan = matched ? (iCloud.plan ?? localPlan) : localPlan
        } else if let linked {
            premerged = sync.combined; rawLocal = nil
            nextPlan = linked.hosting ? localPlan : linked.plan
        } else {
            premerged = nil; rawLocal = localSnapshot
            nextPlan = localPlan
        }
        if plan != nextPlan { plan = nextPlan }
        guard let source = premerged ?? rawLocal else {
            _ = rebuildGate.next()
            rebuildInFlight = false
            lastPresentation = nil
            if snapshot != nil { snapshot = nil }
            if !periods.isEmpty { periods = [] }
            return
        }
        let calendar = billingCalendar
        let currentActivity = visibleActivity(at: now)
        let currentScope = account?.syncID
        let synced = hasSyncedUsage(at: now)
        let signature = PresentationSignature(
            contentID: source.contentID, openClaw: source.openClaw,
            day: calendar.startOfDay(for: source.date), online: online,
            freshScope: premerged == nil ? fresh : nil, activeScope: currentScope,
            plan: nextPlan, timeZone: calendar.timeZone.identifier,
            activityScope: currentActivity?.scope, activityChecked: currentActivity?.checked,
            verifiedSync: synced
        )
        if signature == lastPresentation, rebuildInFlight || (snapshot != nil && !periods.isEmpty) { return }
        lastPresentation = signature
        rebuildInFlight = true
        let ticket = rebuildGate.next()
        let gate = rebuildGate
        let renewalDay = nextPlan?.day ?? 1
        let useOnline = online
        rebuildQueue.async { [weak self] in
            guard gate.isCurrent(ticket) else { return }
            let resolved = premerged ?? rawLocal?.localView(online: useOnline, scope: fresh)
            guard gate.isCurrent(ticket) else { return }
            let built = resolved?.estimatedWindows(renewalDay, calendar: calendar,
                                                   activity: currentActivity, scope: currentScope,
                                                   now: now, verifiedSync: synced, includeArchive: true) ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self, gate.isCurrent(ticket) else { return }
                self.rebuildInFlight = false
                self.snapshot = resolved
                self.periods = built
            }
        }
    }

    func hasSyncedUsage(at now: Date = Date()) -> Bool {
        let shared = iCloud.result != nil && online && account?.fresh(now) == true && iCloud.matches(account?.syncID)
        return linked != nil || shared || (cloud.committed && cloud.matched && cloud.signedIn &&
                                            !cloud.paused && cloud.combined != nil)
    }

    func rebuild(at now: Date = Date()) {
        _ = rebuildGate.next()
        rebuildInFlight = false
        lastPresentation = nil
        periods = snapshot?.estimatedWindows(plan?.day ?? 1, calendar: billingCalendar,
                                             activity: visibleActivity(at: now), scope: account?.syncID,
                                             now: now, verifiedSync: hasSyncedUsage(at: now), includeArchive: true) ?? []
    }

    private func clearActivity() {
        activityRequest += 1
        lastActivityCheck = .distantPast
        checkingActivity = false
        activity = nil
    }

    private func refreshActivity(_ scope: String, force: Bool) {
        guard !checkingActivity, force || Date().timeIntervalSince(lastActivityCheck) >= 900 else { return }
        if activity == nil {
            activity = dailyHistory.read(scope: scope, calendar: billingCalendar)
        }
        checkingActivity = true
        lastActivityCheck = Date()
        activityRequest += 1
        let request = activityRequest
        DispatchQueue.global(qos: .utility).async {
            let report = try? AccountReader.readActivity(for: scope)
            DispatchQueue.main.async { [weak self] in
                guard let self, request == self.activityRequest, self.online,
                      self.account?.syncID == scope else { return }
                self.checkingActivity = false
                if let report {
                    self.activity = self.dailyHistory.update(report, scope: scope, calendar: self.billingCalendar)
                    self.presentTotals()
                }
            }
        }
    }

    func refreshAccount(force: Bool, refreshHistory: Bool = false) {
        guard online && !checking else { return }
        if !force, let record = account, Date().timeIntervalSince(record.checked) < 110,
           record.weekly?.valid(at: Date()) != false { return }
        checking = true
        let request = generation
        DispatchQueue.global(qos: .utility).async {
            let status = try? AccountReader.read()
            let history = ResetHistory(for: status, now: Date())
            DispatchQueue.main.async { [weak self] in
                guard let self, request == self.generation else { return }
                self.checking = false
                self.readFailed = status == nil
                if self.account?.syncID != status?.syncID { self.clearActivity() }
                if status != nil && status?.syncID == nil { self.dailyHistory.clear() }
                self.resetHistory = history
                self.account = status
                self.accountExpiry?.invalidate()
                if let status {
                    self.accountExpiry = Timer.scheduledTimer(withTimeInterval: max(0.1, status.checked.timeIntervalSinceNow + 300.1),
                                                              repeats: false) { [weak self] _ in
                        Task { @MainActor in self?.updateSync() }
                    }
                }
                if let scope = status?.syncID { self.refreshActivity(scope, force: refreshHistory) }
                self.atReset?.invalidate()
                if let deadline = status?.weekly?.resets {
                    self.atReset = Timer.scheduledTimer(withTimeInterval: max(0.5, deadline.timeIntervalSinceNow + 0.5),
                                                        repeats: false) { [weak self] _ in
                        Task { @MainActor in self?.refreshAccount(force:true) }
                    }
                }
                self.updateSync()
            }
        }
    }

    var lastLocalScan: Date? { localSnapshot?.date ?? snapshot?.date }

    // Opening a window should pick up local work straight away. Reserve a
    // forced account-history download and cloud sync for explicit refresh.
    func scanOnOpen() { reload(force: false, opening: true) }

    func reload(force: Bool = true, opening: Bool = false) {
        if force && (cloud.committed || iCloud.enabled) { requestCloudRefresh = true }
        refreshAccount(force: force || opening, refreshHistory: force)
        openClaw.refresh(calendar: agentCalendar, force: force || opening)
        guard !loading else { return }
        loading = true
        queue.async { [scanner] in
            var result = scanner.scan()
            let hermes = Hermes.scan()
            if !hermes.isEmpty {
                result.events.append(contentsOf: hermes)
                result.contentID = UUID()
            }
            let reading = result
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.localSnapshot = reading
                self.localSnapshot?.openClaw = self.openClaw.history.days
                self.loading = false
                self.updateSync()
            }
        }
    }

    func quota(at now: Date) -> QuotaDisplay {
        QuotaDisplay(online: online, checking: checking, report: account, now: now)
    }

    #if RENDER
    func loadSampleHistory(at now: Date, from folder: URL) {
        resetHistory = ResetHistory(for: account, now: now, in: folder)
    }
    #endif

    func visibleResetHistory(at now: Date) -> ResetHistory? {
        guard online, !checking, let account, account.fresh(now), let history = resetHistory,
              account.syncID == history.scope else { return nil }
        return history
    }

    func visibleActivity(at now: Date) -> AccountActivity? {
        guard online, let account, account.fresh(now), let scope = account.syncID,
              let activity, activity.scope == scope else { return nil }
        return activity
    }
}

let panelWidth: CGFloat = 404

struct BackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Back", systemImage: "chevron.left").font(.callout.weight(.medium))
                .padding(.vertical, 3).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(accent)
            .keyboardShortcut(.cancelAction)
    }
}

struct Setup: View {
    @ObservedObject var meter: Meter
    var back: () -> Void
    var close: () -> Void
    @State private var fee: String
    @State private var day: Int
    @State private var live: Bool
    @State private var reading = false
    @State private var invoiceMessage: String?

    init(meter: Meter, back: @escaping () -> Void = {}, close: @escaping () -> Void) {
        self.meter = meter
        self.back = back
        self.close = close
        _fee = State(initialValue: meter.plan.map { String(format: "%.2f", $0.price) } ?? "")
        _day = State(initialValue: meter.plan?.day ?? 0)
        _live = State(initialValue: UserDefaults.standard.object(forKey: "online") == nil || meter.online)
    }

    var valid: Plan? { Plan(day: day, price: Plan.parseFee(fee) ?? 0) }

    private func readInvoice() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.prompt = "Read invoice"
        panel.message = "Choose your current ChatGPT invoice. ChatGPT Cost Lens reads the billing period on this Mac and keeps no copy."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        reading = true
        Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) {
                Invoice.renewalDay(in: url)
            }.value
            reading = false
            if let found {
                day = found
                invoiceMessage = "Found Day \(found). Check the dates below before saving."
            } else {
                invoiceMessage = "No change. Check your current invoice or select the day below."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                BackButton(action: back)
                Spacer()
                ExternalLink("Open ChatGPT billing", destination: URL(string: "https://chatgpt.com/#settings/Billing")!)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("When does your ChatGPT plan renew?").font(.title2.bold())
                if meter.plan == nil {
                    Text("Compare your monthly fee with the estimated API cost.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 12) {
                Button(reading ? "Reading…" : "Read invoice PDF…", action: readInvoice)
                Text(invoiceMessage ?? "Find your renewal day automatically. Your PDF stays on this Mac.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Text("Monthly renewal day")
                Spacer()
                Picker("Monthly renewal day", selection: Binding(get: { day }, set: {
                    day = $0
                    invoiceMessage = nil
                })) {
                    Text("Select day").tag(0)
                    ForEach(1...31, id: \.self) { n in Text("Day \(n)").tag(n) }
                }.labelsHidden().frame(width: 120)
            }
            DisclosureGroup("Subscribed on your phone?") {
                Text("iPhone Settings → your name → Subscriptions → ChatGPT\nGoogle Play → profile → Payments & subscriptions → Subscriptions")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.font(.callout).disclosureGroupStyle(DashboardDisclosureStyle())
            HStack {
                Text("Monthly fee in USD")
                Spacer()
                TextField("Amount", text: $fee).textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing).frame(width: 120).accessibilityLabel("Monthly fee in USD")
            }
            HStack {
                ForEach([20, 100, 200, 500], id: \.self) { amount in
                    Button("$\(amount)") { fee = String(amount) }.buttonStyle(.bordered)
                }
            }
            if !fee.isEmpty && Plan(day: 1, price: Plan.parseFee(fee) ?? 0) == nil {
                Text("Enter a positive fee with up to two decimal places.").font(.caption).foregroundStyle(.orange)
            }
            if day > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    let period = Snapshot(date: meter.snapshot?.date ?? Date()).windows(day,calendar:meter.billingCalendar)[0]
                    Text(range(period) + "  ·  \(period.dayCount) days").font(.headline)
                    Text("Next renewal " + stamp(period.to,calendar:period.calendar) + (day >= 29 ? ". Short months use the last available day." : "."))
                }.font(.callout).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }
            Toggle("Show weekly allowance left in the menu bar", isOn: $live)
            Text("Uses your Codex sign-in for limits and resets. Keeps up to 135 days of daily token totals on this Mac. Turning checks off clears them." + (meter.mode == .local ? "" : " It also pauses sync."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Button(meter.plan == nil ? "Use last 30 days" : "Cancel") {
                    if meter.plan == nil { ProductAnalytics.shared.track(.planSetup, mode: meter.mode, outcome: .skipped) }
                    if meter.plan == nil { meter.configure(nil, live: live) }
                    close()
                }
                Spacer()
                Button("Save plan") {
                    guard let valid else { return }
                    ProductAnalytics.shared.track(.planSetup, mode: meter.mode, outcome: .success)
                    meter.configure(valid, live: live)
                    close()
                }.disabled(valid == nil || !meter.canEditPlan).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.disabled(reading).padding(20).frame(width: panelWidth)
    }
}

struct Allowance: View {
    let showHistory: () -> Void
    @ObservedObject var meter: Meter
    let now: Date
    private var usageLink: some View {
        ExternalLink("View in ChatGPT", destination: URL(string: "https://chatgpt.com/settings/usage")!)
            .font(.callout.weight(.medium)).foregroundStyle(accent).accessibilityLabel("Open ChatGPT usage")
    }

    var body: some View {
        if meter.online {
            let live = meter.account.flatMap { $0.fresh(now) ? $0 : nil }
            let quota = meter.quota(at: now)
            let history = meter.visibleResetHistory(at: now)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Weekly Codex allowance", systemImage: "calendar").font(.headline)
                    Spacer()
                    if let left = quota.percentage, let weekly = live?.weekly {
                        let checked = "Codex checked " + stamp(weekly.recorded) + " at " + time(weekly.recorded)
                        Text(left + " left").font(.system(size: 20, weight: .semibold))
                            .monospacedDigit().foregroundStyle(accent)
                            .help(checked).accessibilityLabel(quota.accessibility + ". " + checked)
                    } else {
                        Text(meter.checking ? "Checking…" : "Unavailable").foregroundStyle(.secondary)
                    }
                }
                if quota.percentage != nil, let weekly = live?.weekly {
                    GeometryReader { box in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.19))
                            Capsule().fill(accent).frame(width: box.size.width * min(1, max(0, weekly.remaining / 100)))
                        }
                    }.frame(height: 6).accessibilityHidden(true)
                }
                HStack {
                    if quota.percentage != nil, let weekly = live?.weekly {
                        let next = "Resets " + stamp(weekly.resets) + " at " + time(weekly.resets)
                        if let last = history?.last {
                            HStack(spacing: 4) {
                                Text(next)
                                Image(systemName: "info.circle").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle()).help(last.help)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(next).accessibilityValue(last.accessibility)
                        } else {
                            Text(next)
                        }
                    }
                    Spacer()
                    usageLink
                }.font(.callout)
                if meter.readFailed && !meter.checking {
                    Text("Check your Codex sign-in, then refresh.").font(.callout)
                }
                HStack {
                    Label("Saved resets", systemImage: "arrow.counterclockwise.circle").fontWeight(.medium)
                    Spacer()
                    if let n = live?.available {
                        Text(compactCount(n) + " available").fullValue(n.formatted() + " available")
                    } else {
                        Text("—").foregroundStyle(.secondary).accessibilityLabel("Unavailable")
                    }
                }.font(.callout)
                if let expiry = live?.nextExpiry, expiry > now {
                    Text("Next expiry " + stamp(expiry) + " at " + time(expiry)).font(.caption).foregroundStyle(.secondary)
                }
                if history != nil {
                    Button(action: showHistory) {
                        Label("Reset history", systemImage: LensSymbol.resetHistory)
                    }.buttonStyle(.plain).foregroundStyle(accent).font(.callout)
                }
            }.fixedSize(horizontal: false, vertical: true)
                .padding(13).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Weekly Codex checks off").foregroundStyle(.secondary)
                    Spacer()
                    usageLink
                }.font(.callout)
                if let saved = meter.snapshot?.weekly, saved.valid(at: now) {
                    Text("Last local record · " + saved.remaining.formatted() + "% left on " + stamp(saved.recorded) + " at " + time(saved.recorded))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct ActivityDetails: View {
    @ObservedObject var meter: Meter
    let period: Period
    let now: Date

    private func result(_ report: AccountActivity.Summary, checked: Date) -> some View {
        let peak = max(1, report.days.map(\.tokens).max() ?? 0)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tokens reported by OpenAI").font(.callout.weight(.medium))
                    Text(compactCount(report.total))
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(accent)
                        .fullValue(report.total.formatted() + " tokens")
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let latest = report.days.first {
                        Text("Through " + stamp(latest.date, calendar: period.calendar))
                    }
                    let day = Calendar.billing.isDate(checked, inSameDayAs: now) ? "" : stamp(checked) + " at "
                    Text("Account checked " + day + time(checked))
                }.font(.callout).foregroundStyle(.secondary)
            }.padding(14)
                .background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
            Text("Daily tokens").font(.headline)
            LazyVStack(spacing: 0) {
                ForEach(report.days) { day in
                    let label = stamp(day.date, calendar: period.calendar)
                    HStack(spacing: 10) {
                        Text(label).frame(width: 70, alignment: .leading)
                        GeometryReader { box in
                            Capsule().fill(Color.secondary.opacity(0.12))
                            Capsule().fill(accent).frame(width: box.size.width * CGFloat(day.tokens) / CGFloat(peak))
                        }.frame(height: 8).accessibilityHidden(true)
                        Text(compactCount(day.tokens)).monospacedDigit()
                            .frame(width: 80, alignment: .trailing)
                    }.frame(height: 32).contentShape(Rectangle())
                        .accessibilityElement(children: .ignore)
                        .fullValue(label + " · " + day.tokens.formatted() + " tokens")
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !meter.online {
                Text("Enable weekly checks to see account activity.")
            } else if let activity = meter.visibleActivity(at: now) {
                if let report = activity.summary(period: period, through: now, activeScope: activity.scope) {
                    result(report, checked: activity.checked)
                } else {
                    Text("No daily totals yet for these dates.").foregroundStyle(.secondary)
                }
            } else if meter.checking || meter.checkingActivity {
                Text("Checking account activity…")
            } else {
                Text("Daily activity unavailable. Check your Codex sign-in and refresh.").foregroundStyle(.secondary)
            }
        }
    }
}

private let secondarySeries = Color(nsColor: NSColor(name: nil) { appearance in
    if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
        return NSColor(srgbRed: 0.04, green: 0.62, blue: 0.53, alpha: 1)
    }
    return NSColor(srgbRed: 0.00, green: 0.54, blue: 0.50, alpha: 1)
})

// Model names and colors follow the same order as the stacked chart.
func modelColor(_ rank: Int) -> Color {
    switch rank {
    case 0: accent
    case 1: secondarySeries
    case 2: Color(nsColor: .systemPurple)
    default: Color(nsColor: .systemIndigo)
    }
}

struct CostShareRow: View {
    let title: String
    let amount: Double
    let total: Double
    let color: Color
    var subtitle: String? = nil
    var approximate = false

    var body: some View {
        let share = total > 0 ? min(1, amount / total) : 0
        let percent = share > 0 && share < 0.01 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0)))
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Text(title).fontWeight(.medium).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(percent).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Text(estimateUSD(amount, modeled: approximate)).font(.headline).monospacedDigit()
                    .frame(minWidth: 68, alignment: .trailing)
                    .fullValue((approximate ? "About " : "") + exactUSD(amount, detailed: true))
            }
            GeometryReader { box in
                Capsule().fill(Color.secondary.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: box.size.width * share)
                    }
            }.frame(height: 6).accessibilityHidden(true)
        }.padding(.vertical, 5).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

// The whole labeled row, including the value and graph, toggles its details.
struct DashboardDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 12).accessibilityHidden(true)
                    configuration.label
                }.frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded {
                configuration.content.padding(.leading, 18)
            }
        }
    }
}

struct PricingDetails: View {
    let period: Period
    let monthlyFee: Double?
    @Binding var byEffort: Bool

    private func requests(_ n: Int) -> String {
        compactCount(n) + (n == 1 ? " request" : " requests")
    }

    private func line(_ title: String, _ item: TokenBill.Line) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(compactCount(item.tokens) + " × " + usd(item.rate, detailed: true) + " / 1M")
                .fullValue(item.tokens.formatted() + " tokens × " + exactUSD(item.rate, detailed: true) + " per million")
                .foregroundStyle(.secondary)
            Text(usd(item.cost, detailed: true)).monospacedDigit().frame(minWidth: 90, alignment: .trailing)
        }.font(.callout).accessibilityElement(children: .combine)
    }

    private func receipt(_ bill: TokenBill) -> some View {
        let tier = (bill.speed == .fast ? "Fast" : "Standard") + (bill.long ? " · Long" : "")
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(tier).fontWeight(.medium)
                Text(requests(bill.requests)).foregroundStyle(.secondary)
                Spacer()
                Text(usd(bill.total, detailed: true)).monospacedDigit()
            }
            line("Regular input", bill.input)
            if bill.reads.tokens > 0 { line("Cache reads", bill.reads) }
            if bill.writes.tokens > 0 { line("Cache writes · 30 min", bill.writes) }
            line("Output incl. reasoning", bill.output)
        }.padding(12).background(Color.secondary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
    }

    private var modelRows: some View {
        let models = period.modelsByCost
        return ForEach(models, id: \.self) { model in
            let bills = period.bills.values.filter { $0.model == model }.sorted { $0.key < $1.key }
            DisclosureGroup {
                ForEach(bills, id: \.key) { receipt($0) }
            } label: {
                CostShareRow(title: modelTitle(model), amount: period.models[model] ?? 0,
                             total: period.estimateTotal, color: modelColor(models.firstIndex(of: model) ?? 0),
                             subtitle: requests(bills.reduce(0) { $0 + $1.requests }))
            }.help(model + " · Input, cache and output prices")
        }
    }

    private var effortRows: some View {
        let order = ReasoningEffort.allCases.filter { period.efforts[$0] != nil }.sorted {
            (period.efforts[$0]?.total ?? 0) > (period.efforts[$1]?.total ?? 0)
        }
        return ForEach(order, id: \.self) { level in
            if let usage = period.efforts[level] {
                DisclosureGroup {
                    let average = usage.total / Double(usage.requests)
                    HStack {
                        Text("Average per request")
                        Spacer()
                        Text(usd(average, detailed: average < 0.01)).fullValue(exactUSD(average, detailed: true))
                    }.font(.callout)
                    if usage.reported == usage.requests {
                        HStack {
                            Text(compactCount(usage.reasoningTokens) + " reasoning tokens")
                                .fullValue(usage.reasoningTokens.formatted() + " reasoning tokens")
                            Spacer()
                            Text(usd(usage.reasoningCost) + " included")
                                .fullValue(exactUSD(usage.reasoningCost, detailed: true) + " included")
                        }.font(.callout)
                    }
                } label: {
                    CostShareRow(title: level.title, amount: usage.total, total: period.estimateTotal,
                                 color: accent, subtitle: requests(usage.requests))
                }
            }
        }
    }

    private func historyRow(_ history: HistoryEstimate) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text("The account report includes additional tokens without model or effort details. We use your average rate from " +
                     requests(history.sampleRequests) + " in the last 30 completed days.")
                    .fixedSize(horizontal: false, vertical: true)
                let rate = history.ratePerMillion.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")).precision(.fractionLength(2...4)))
                Text(compactCount(history.tokens) + " tokens × " + rate + " per 1M")
                    .fullValue(history.tokens.formatted() + " tokens at " + exactUSD(history.ratePerMillion, detailed: true) + " per million")
            }.font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            CostShareRow(title: "Other usage", amount: history.cost, total: period.estimateTotal,
                         color: .secondary, approximate: true)
        }
    }

    private var pricingNotes: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 9) {
                if period.available {
                    let active = period.dayCount > 1 ? " · " + days(period.active.count) : ""
                    Text(usd(period.total) + " across " + requests(period.requests) + active)
                        .fullValue(exactUSD(period.total, detailed: true) + " across " + period.requests.formatted() + " requests" + active)
                }
                Text(byEffort
                     ? "Reasoning tokens are included in output. Average cost also depends on the model and task."
                     : "Standard rates apply unless Fast is confirmed. Long rates apply above 272K input tokens per request.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 20) {
                    ExternalLink("How it’s calculated", destination: URL(string: "https://github.com/shimoverse/codex-cost-lens/blob/main/docs/methodology.md")!)
                    ExternalLink("OpenAI prices", destination: URL(string: "https://developers.openai.com/api/docs/pricing")!)
                }
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        } label: {
            Label("Pricing details", systemImage: "info.circle").font(.callout.weight(.medium))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if period.hasEstimate {
                HStack(alignment: .firstTextBaseline) {
                    Text(period.estimateLabel).font(.system(size: 26, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.65).fullValue(period.estimateDescription)
                    Text("at API rates").foregroundStyle(.secondary)
                    Spacer()
                    if let monthlyFee {
                        Label("Monthly fee " + usd(monthlyFee), systemImage: "creditcard")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            if period.available {
                Picker("Group costs", selection: $byEffort) {
                    Text("By model").tag(false)
                    Text("By effort").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                if byEffort { effortRows } else { modelRows }
            } else {
                Label(period.history == nil ? "No model costs for these dates." : "Model details aren’t available for these dates.",
                      systemImage: "cpu").foregroundStyle(.secondary)
            }
            if let history = period.history { historyRow(history) }
            Divider()
            pricingNotes
        }.disclosureGroupStyle(DashboardDisclosureStyle())
    }
}

private struct DashboardButtonStyle: ButtonStyle {
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .font(.body.weight(.semibold)).foregroundStyle(accent)
            .padding(.horizontal, 13).frame(maxWidth: .infinity, minHeight: 38)
            .background(accent.opacity(configuration.isPressed ? 0.24 : hovering ? 0.16 : 0.09), in: shape)
            .overlay(shape.strokeBorder(accent.opacity(contrast == .increased ? 1 : hovering ? 0.48 : 0.24)))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct Panel: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject var meter: Meter
    @ObservedObject var navigation: PanelRouter

    private var selected: MenuPeriod? {
        get { navigation.path.selected }
        nonmutating set { navigation.path.selected = newValue }
    }
    private var selection: MenuPeriod { .selection(selected, plan: meter.plan) }
    private var index: Int { selection.rawValue }

    private var periodSelector: some View {
        let selectedText = colorScheme == .dark ? Color.black : Color.white
        return HStack(spacing: 2) {
            ForEach(MenuPeriod.choices(plan: meter.plan), id: \.self) { option in
                let chosen = selection == option
                Button { selected = option } label: {
                    Text(option.label).font(.callout.weight(chosen ? .semibold : .regular))
                        .foregroundStyle(chosen ? selectedText : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(chosen ? Color.primary : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(chosen ? [.isSelected] : [])
            }
        }.padding(3).background(Color.secondary.opacity(0.12), in: Capsule())
            .overlay { if contrast == .increased { Capsule().strokeBorder(Color.primary) } }
            .accessibilityElement(children: .contain).accessibilityLabel("Estimate period")
    }

    private func pastCycles(_ periods: [Period]) -> some View {
        Menu {
            ForEach(MenuPeriod.past, id: \.self) { option in
                let p = periods[option.rawValue]
                let name = range(p) + "   " + p.estimateLabel
                Button { selected = option } label: {
                    if selection == option { Label(name, systemImage: "checkmark") }
                    else { Text(name) }
                }
            }
        } label: {
            Text("Past cycles").foregroundStyle(MenuPeriod.past.contains(selection) ? accent : Color.primary)
        }.menuStyle(.borderlessButton).fixedSize().font(.callout)
    }

    private func summary(_ snap: Snapshot, _ periods: [Period]) -> some View {
        let p = periods[index]
        let past = MenuPeriod.past.contains(selection)
        return VStack(alignment: .leading, spacing: 11) {
            #if RENDER
            Allowance(showHistory: { navigation.openDashboard?(selection, .resets) }, meter: meter, now: snap.date)
            #else
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Allowance(showHistory: { navigation.openDashboard?(selection, .resets) }, meter: meter, now: context.date)
            }
            #endif
            periodSelector
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(past ? "Past cycle API estimate" : "Estimate at OpenAI API rates")
                        .font(.headline)
                    Spacer()
                    Text(range(p)).foregroundStyle(.secondary).font(.callout)
                }
                HStack(alignment: .firstTextBaseline) {
                    if p.hasEstimate {
                        Text(p.estimateLabel).font(.system(size: 31, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .fullValue(p.estimateDescription)
                    } else {
                        Text("No estimate for these dates").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if meter.plan != nil { pastCycles(periods) }
                }
            }
            if selection == .rolling, meter.plan != nil,
               let detail = rollingDetail(p, comparedTo: periods[MenuPeriod.current.rawValue]) {
                Text(detail).font(.callout.weight(.medium)).foregroundStyle(accent)
            }
            Button { navigation.openDashboard?(selection, nil) } label: {
                HStack(spacing: 9) {
                    Label("Open dashboard", systemImage: "chart.bar.fill")
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
            }.buttonStyle(DashboardButtonStyle()).accessibilityLabel("Open dashboard")
                .help("See daily costs, messages, projects and pricing")
                .accessibilityHint("Shows daily costs, messages, projects and pricing for the selected dates")
        }
    }

    private func openPlan() {
        guard meter.canEditPlan, !meter.cloud.authorizing else { return }
        ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .plan)
        navigation.path.open(.plan)
    }

    private func openSync() {
        ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .sync)
        navigation.path.open(.sync)
        #if !RENDER
        if meter.online { meter.refreshAccount(force: true) }
        #endif
    }

    private func leaveSync() {
        if meter.sync.pending { meter.sync.cancel() }
        meter.cancelGoogle()
        UserDefaults.standard.set(true, forKey: "seenSetup")
        navigation.path.back()
    }

    var body: some View {
        page
            .frame(width: panelWidth)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: meter.plan) { selected = nil }
    }

    @ViewBuilder private var page: some View {
        switch navigation.path.page {
        case .plan:
            Setup(meter: meter, back: { navigation.path.back() },
                  close: { navigation.path.finishPlan() })
        case .welcome, .sync:
            SyncChoices(meter: meter, sync: meter.sync, cloud: meter.cloud,
                        firstRun: navigation.path.page == .welcome, showPlan: openPlan, close: leaveSync)
        case .updates:
            UpdateSettings { navigation.path.back() }
        case .overview:
            overview
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CostLensTitle()
                Spacer()
                Button(meter.cloud.committed ? "Google sync" : meter.iCloud.enabled ? "iCloud sync" : meter.linked.map { "\($0.sources.count + 1) Macs" } ?? "Sync Macs", action: openSync)
                    .controlSize(.small)
                if meter.canEditPlan {
                    Button(meter.plan == nil ? "Set up plan" : "Edit plan", action: openPlan).controlSize(.small)
                }
            }
            if let snap = meter.snapshot, meter.periods.count >= 6 {
                summary(snap, meter.periods)
            } else { Text("Checking local usage…").padding(.vertical, 12) }
            Divider()
            HStack {
                Button { meter.reload() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .medium))
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(meter.loading || meter.checking)
                    .help("Refresh now").accessibilityLabel("Refresh now")
                VStack(alignment: .leading, spacing: 1) {
                    Text(meter.loading ? "Scanning…" : meter.lastLocalScan.map { "Local scan " + time($0) } ?? "Local scan")
                        .foregroundStyle(.secondary)
                    Button("v" + AppUpdates.version) { navigation.path.open(.updates) }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                        .help("Version and automatic updates")
                        .accessibilityLabel("Version " + AppUpdates.version + " and updates")
                }
                Spacer()
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power").font(.system(size: 14, weight: .medium))
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Quit ChatGPT Cost Lens").accessibilityLabel("Quit ChatGPT Cost Lens")
            }.font(.callout)
        }.padding(18).frame(width: panelWidth)
    }
}

struct MenuQuotaLabel: View {
    let quota: QuotaDisplay

    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: CostLensMark.menuIcon).renderingMode(.template)
            Text(quota.title).monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quota.accessibility)
        .help(quota.accessibility)
    }
}

@MainActor final class PanelRouter: ObservableObject {
    @Published var path: PanelNavigation
    var openDashboard: ((MenuPeriod, DashboardPage?) -> Void)?
    init(_ initial: PanelNavigation.Page = .overview, selected: MenuPeriod? = nil) {
        path = PanelNavigation(initial, selected: selected)
    }
}

// A single key-capable menu panel owns the entire route. File pickers and
// browser authorization use this window as their presentation context.
@MainActor final class LensWindow: NSPanel, NSWindowDelegate {
    private let meter: Meter
    let router: PanelRouter
    private let area: NSRect
    private let anchor: NSRect?
    var closed: (() -> Void)?
    override var canBecomeKey: Bool { true }

    init(meter: Meter, router: PanelRouter, area: NSRect, anchor: NSRect?) {
        self.meter = meter
        self.router = router
        self.area = area
        self.anchor = anchor
        super.init(contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 400),
                   styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "ChatGPT Cost Lens"
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        delegate = self

        let page = Panel(meter: meter, navigation: router)
        let body = page
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] height in
                DispatchQueue.main.async { self?.resize(to: height) }
            }
        let host = NSHostingView(rootView: ScrollView(.vertical) { body }
            .scrollBounceBehavior(.basedOnSize).frame(width: panelWidth))
        // The title bar is hidden. Reserve no title inset above the first
        // row, or macOS will clip the bottom controls by that same amount.
        host.safeAreaRegions = []
        host.sizingOptions = []
        contentView = host
        host.layoutSubtreeIfNeeded()
        // Compute the initial height before ordering the panel on screen.
        resize(to: NSHostingView(rootView: page).fittingSize.height)
    }

    private func resize(to height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        let next = PanelNavigation.frame(height: ceil(height), width: panelWidth, area: area, anchor: anchor)
        if next != frame { setFrame(next, display: true, animate: false) }
    }

    override func cancelOperation(_ sender: Any?) {
        if meter.cloud.authorizing { meter.cancelGoogle() }
        else if router.path.page == .overview || router.path.page == .welcome { close() }
        else {
            if meter.sync.pending { meter.sync.cancel() }
            router.path.back()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // This accessory has no main menu to dispatch the standard editing shortcuts.
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           firstResponder is NSTextView, let key = event.charactersIgnoringModifiers,
           let action = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)),
                         "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:))][key] {
            return NSApp.sendAction(action, to: firstResponder, from: self)
        }
        return super.performKeyEquivalent(with: event)
    }

    func windowDidResignKey(_ notification: Notification) {
        // A status-button click is handled by toggle(). A system dialog can
        // temporarily take focus without discarding an invoice or login flow.
        if anchor?.contains(NSEvent.mouseLocation) == true { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.isKeyWindow, self.attachedSheet == nil,
                  NSApp.modalWindow == nil, !self.meter.cloud.authorizing else { return }
            if self.meter.sync.pending { return }
            if self.router.path.page == .plan {
                // Users can follow billing links and come back
                // without losing their draft or covering the browser.
                self.orderOut(nil)
            } else {
                self.close()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        meter.cancelGoogle()
        if meter.sync.pending { meter.sync.cancel() }
        meter.syncWindow = nil
        closed?()
    }
}

#if !RENDER
@MainActor final class Controller: NSObject, NSApplicationDelegate {
    private let meter = Meter()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var window: LensWindow?
    private var dashboard: DashboardWindow?
    private var updates: AnyCancellable?
    private var selected: MenuPeriod?

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProductAnalytics.shared.start()
        AppUpdates.shared.start { [weak self] in
            guard let self, self.window == nil, self.dashboard == nil, NSApp.modalWindow == nil else { return false }
            return !self.meter.loading && !self.meter.checking && !self.meter.checkingActivity &&
                !self.meter.cloud.authorizing && !self.meter.cloud.busy && !self.meter.iCloud.busy &&
                !self.meter.sync.pending && !self.meter.sync.exchanging
        }
        if let button = item.button {
            button.image = CostLensMark.menuIcon
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            button.target = self
            button.action = #selector(toggle)
        }
        updates = meter.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.updateLabel() }
        updateLabel()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showResetHistory(_:)),
            name: Notification.Name("local.costlens.ResetAlerts.openHistory"), object: nil)
        if CommandLine.arguments.contains("--reset-history") { showResetHistory(nil); return }
        if meter.plan == nil && meter.sync.state == nil && !meter.cloud.committed &&
            !UserDefaults.standard.bool(forKey: "seenSetup") { present(.welcome) }
    }

    private func updateLabel() {
        let quota = meter.quota(at: Date())
        item.button?.title = quota.title
        item.button?.setAccessibilityLabel(quota.accessibility)
        item.button?.toolTip = window == nil ? quota.accessibility : nil
    }

    @objc private func toggle() {
        if let window {
            guard window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            if window.isVisible { window.close() }
            else { meter.scanOnOpen(); window.makeKeyAndOrderFront(nil) }
        } else { present(.overview) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window { meter.scanOnOpen(); window.makeKeyAndOrderFront(nil) }
        else if let dashboard { dashboard.show() }
        else { present(.overview) }
        return false
    }

    @objc private func showResetHistory(_ notification: Notification?) {
        guard window?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        openDashboard(meter.dashboardPeriod ?? .selection(selected, plan: meter.plan), page: .resets)
    }

    private func openDashboard(_ period: MenuPeriod, page: DashboardPage?) {
        window?.close()
        meter.dashboardPeriod = period
        if let page { meter.dashboardPage = page }
        if dashboard == nil {
            let browser = DashboardWindow(meter: meter, selection: period)
            browser.closed = { [weak self] in
                self?.dashboard = nil
                self?.meter.dashboardPage = .daily
            }
            dashboard = browser
        }
        dashboard?.show()
    }

    private func present(_ page: PanelNavigation.Page) {
        guard window == nil, let screen = item.button?.window?.screen ?? NSScreen.main else { return }
        let rect = item.button?.window?.frame
        let anchor = rect.flatMap { $0.intersects(screen.frame) ? $0 : nil }
        let router = PanelRouter(page, selected: selected)
        router.openDashboard = { [weak self] period, page in
            self?.openDashboard(period, page: page)
        }
        let panel = LensWindow(meter: meter, router: router, area: screen.visibleFrame, anchor: anchor)
        window = panel
        meter.syncWindow = panel
        panel.closed = { [weak self] in
            self?.selected = router.path.selected
            self?.window = nil
            self?.updateLabel()
        }
        updateLabel()
        panel.makeKeyAndOrderFront(nil)
        ProductAnalytics.shared.track(.engagement, mode: meter.mode, entry: .menu)
        meter.scanOnOpen()
    }
}

#if !ICLOUD_DEVICE_CHECK
@main struct CostLens {
    @MainActor static func main() {
        let app = NSApplication.shared
        let controller = Controller()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
#endif
#endif
