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

struct CostLensTitle: View {
    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: MenuQuotaLabel.icon).renderingMode(.template)
                .foregroundStyle(accent).accessibilityHidden(true)
            Text("Cost Lens").font(.system(size: 15, weight: .semibold))
        }
    }
}

@MainActor final class Meter: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var periods: [Period] = []
    @Published var plan: Plan?
    @Published var loading = false
    @Published var checking = false
    @Published var account: AccountStatus?
    @Published var activity: AccountActivity?
    @Published private(set) var checkingActivity = false
    private var lastActivityCheck = Date.distantPast
    private var activityRequest = 0
    private let dailyHistory = ActivityHistory()
    @Published var readFailed = false
    @Published var online: Bool
    let sync: LocalSync
    let cloud: CloudSync
    weak var syncWindow: NSWindow?
    private var previousPairing = false
    private var accountExpiry: Timer?
    private var requestCloudRefresh = false
    var mode: ProductAnalytics.Mode { cloud.committed ? .google : sync.state == nil ? .local : .code }
    var billingCalendar: Calendar { cloud.calendar ?? linked?.calendar ?? .billing }
    var canEditPlan: Bool {
        cloud.committed ? (cloud.matched && cloud.signedIn && !cloud.busy) : sync.state?.hosting != false
    }
    private var localSnapshot: Snapshot?
    private var localPlan: Plan?
    private var atReset: Timer?
    private let scanner = Scanner()
    private let queue = DispatchQueue(label: "local.costlens.scan", qos: .utility)
    private var timer: Timer?
    private var generation = 0

    init(start: Bool = true) {
        cloud = CloudSync(load: start)
        sync = LocalSync(load: start && !cloud.committed)
        localPlan = start && !cloud.committed ? Plan.load() : nil
        plan = localPlan
        online = start && UserDefaults.standard.bool(forKey: "online")
        if start {
            if cloud.committed { try? sync.retire() }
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
            cloud.migrated = { [weak self] in
                guard let self else { return }
                self.localPlan = nil
                UserDefaults.standard.set(true, forKey: "seenSetup")
                try self.sync.retire()
            }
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
            else { value.save(); localPlan = value }
        }
        online = live
        UserDefaults.standard.set(live, forKey: "online")
        UserDefaults.standard.set(true, forKey: "seenSetup")
        generation += 1
        clearActivity()
        checking = false
        readFailed = false
        if !live { dailyHistory.clear(); account = nil; atReset?.invalidate() }
        updateSync()
        reload()
    }

    var linked: SyncState? { cloud.committed || sync.combined == nil ? nil : sync.active }

    func startGoogle(entry: ProductAnalytics.Entry, restart: Bool = false) {
        guard let syncWindow, !sync.pending else { return }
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
        if !cloud.committed {
            sync.update(scope: active?.syncID, snapshot: localSnapshot, plan: localPlan,
                        checked: active?.checked ?? .distantPast)
        }
        let refresh = requestCloudRefresh && !checking && !loading
        if refresh { requestCloudRefresh = false }
        cloud.observe(account: active, local: localSnapshot, force: refresh)
        presentTotals()
    }

    private func presentTotals() {
        let fresh = account?.fresh(Date()) == true ? account?.syncID : nil
        if cloud.committed {
            if cloud.matched, cloud.signedIn, !cloud.paused, let combined = cloud.combined {
                snapshot = combined
            } else {
                snapshot = localSnapshot?.localView(online: online, scope: fresh)
            }
            plan = cloud.plan
        } else if let linked {
            snapshot = sync.combined
            plan = linked.hosting ? localPlan : linked.plan
        } else {
            snapshot = localSnapshot?.localView(online: online, scope: fresh)
            plan = localPlan
        }
        rebuild()
    }

    func rebuild(at now: Date = Date()) {
        let verified = linked != nil || (cloud.committed && cloud.matched && cloud.signedIn &&
                                          !cloud.paused && cloud.combined != nil)
        periods = snapshot?.estimatedWindows(plan?.day ?? 1, calendar: billingCalendar,
                                             activity: visibleActivity(at: now), scope: account?.syncID,
                                             now: now, verifiedSync: verified) ?? []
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
            DispatchQueue.main.async { [weak self] in
                guard let self, request == self.generation else { return }
                self.checking = false
                self.readFailed = status == nil
                if self.account?.syncID != status?.syncID { self.clearActivity() }
                if status != nil && status?.syncID == nil { self.dailyHistory.clear() }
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

    func reload(force: Bool = true) {
        if force && cloud.committed { requestCloudRefresh = true }
        refreshAccount(force: force, refreshHistory: force)
        guard !loading else { return }
        loading = true
        queue.async { [scanner] in
            var result = scanner.scan()
            result.events.append(contentsOf: Hermes.scan())
            let reading = result
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.localSnapshot = reading
                self.loading = false
                self.updateSync()
            }
        }
    }

    func quota(at now: Date) -> QuotaDisplay {
        QuotaDisplay(online: online, checking: checking, report: account, now: now)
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
        panel.message = "Choose your current ChatGPT invoice. Cost Lens reads the billing period on this Mac and keeps no copy."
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
                Link(destination: URL(string: "https://chatgpt.com/#settings/Billing")!) {
                    Label("Open ChatGPT billing", systemImage: "arrow.up.right.square")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("When does your ChatGPT plan renew?").font(.title2.bold())
                if meter.plan == nil {
                    Text("Add your plan to compare the API estimate with your monthly fee. You can do this later.")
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
            Text("iPhone Settings → your name → Subscriptions → ChatGPT\nGoogle Play → profile → Payments & subscriptions → Subscriptions")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
    @ObservedObject var meter: Meter
    let now: Date
    private var usageLink: some View {
        Link("View in ChatGPT ↗", destination: URL(string: "https://chatgpt.com/settings/usage")!)
            .font(.callout.weight(.medium)).foregroundStyle(accent).accessibilityLabel("Open ChatGPT usage")
    }

    var body: some View {
        if meter.online {
            let live = meter.account.flatMap { $0.fresh(now) ? $0 : nil }
            let quota = meter.quota(at: now)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Weekly Codex allowance").font(.headline)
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
                        Text("Resets " + stamp(weekly.resets) + " at " + time(weekly.resets))
                    }
                    Spacer()
                    usageLink
                }.font(.callout)
                if meter.readFailed && !meter.checking {
                    Text("Check your Codex sign-in, then refresh.").font(.callout)
                }
                HStack {
                    Text("Saved resets").fontWeight(.medium)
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

    private func result(_ report: AccountActivity.Summary) -> some View {
        let peak = max(1, report.days.map(\.tokens).max() ?? 0)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tokens reported by OpenAI").font(.callout.weight(.medium))
                Text(compactCount(report.total))
                    .font(.system(size: 31, weight: .semibold, design: .rounded))
                    .foregroundStyle(accent)
                    .fullValue(report.total.formatted() + " tokens")
                if let latest = report.days.first {
                    Text("Through " + stamp(latest.date, calendar: period.calendar))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
            Text("Daily tokens").font(.headline)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(report.days) { day in
                        let label = stamp(day.date, calendar: period.calendar)
                        HStack(spacing: 10) {
                            Text(label).frame(width: 58, alignment: .leading)
                            GeometryReader { box in
                                Capsule().fill(Color.secondary.opacity(0.12))
                                Capsule().fill(accent).frame(width: box.size.width * CGFloat(day.tokens) / CGFloat(peak))
                            }.frame(height: 6).accessibilityHidden(true)
                            Text(compactCount(day.tokens)).monospacedDigit()
                                .frame(width: 76, alignment: .trailing)
                        }.frame(height: 29).contentShape(Rectangle())
                            .accessibilityElement(children: .ignore)
                            .fullValue(label + " · " + day.tokens.formatted() + " tokens")
                    }
                }.padding(.trailing, 8)
            }.frame(height: CGFloat(min(9, report.days.count)) * 29)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ChatGPT account activity").font(.headline)
                Spacer()
                Text(range(period)).font(.callout).foregroundStyle(.secondary)
            }
            if !meter.online {
                Text("Enable weekly checks to see account activity.")
            } else if let activity = meter.visibleActivity(at: now) {
                if let report = activity.summary(period: period, through: now, activeScope: activity.scope) {
                    result(report)
                } else {
                    Text("No daily totals yet for these dates.").foregroundStyle(.secondary)
                }
            } else if meter.checking || meter.checkingActivity {
                Text("Checking account activity…")
            } else {
                Text("Daily activity unavailable. Check your Codex sign-in and refresh.").foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct PricingDetails: View {
    let period: Period
    let monthlyFee: Double?
    @Binding var byEffort: Bool

    private func amount(_ value: Double) -> String {
        usd(value, detailed: true)
    }

    private func line(_ title: String, _ item: TokenBill.Line) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(amount(item.cost)).monospacedDigit().fullValue(exactUSD(item.cost, detailed: true))
            }
            Text(compactCount(item.tokens) + " × " + amount(item.rate) + " / 1M tokens")
                .fullValue(item.tokens.formatted() + " tokens × " + amount(item.rate) + " per million")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.callout)
    }

    private func effortCard(_ level: ReasoningEffort, _ usage: EffortUsage) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(level.title).fontWeight(.semibold)
                Spacer()
                if period.efforts.count > 1 {
                    Text(amount(usage.total)).fontWeight(.medium).monospacedDigit()
                        .fullValue(exactUSD(usage.total, detailed: true))
                }
            }.foregroundStyle(accent)
            let unit = usage.requests == 1 ? " request" : " requests"
            let average = usage.total / Double(usage.requests)
            Text(compactCount(usage.requests) + unit + " · " + usd(average, detailed: average < 0.01) + " avg. per request")
                .font(.callout)
                .fullValue(usage.requests.formatted() + unit + " · " + exactUSD(average, detailed: true) + " avg. per request")
            if usage.reported == usage.requests {
                let suffix = usage.reasoningTokens == 1 ? " reasoning token" : " reasoning tokens"
                Text(compactCount(usage.reasoningTokens) + suffix + " · " + amount(usage.reasoningCost) + " included")
                    .font(.callout).foregroundStyle(.secondary)
                    .fullValue(usage.reasoningTokens.formatted() + suffix + " · " + exactUSD(usage.reasoningCost, detailed: true) + " included")
            }
        }.fixedSize(horizontal: false, vertical: true)
            .padding(12).background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var rows: some View {
        if byEffort {
            ForEach(ReasoningEffort.allCases, id: \.self) { level in
                if let usage = period.efforts[level] { effortCard(level, usage) }
            }
        } else {
            ForEach(period.bills.keys.sorted(), id: \.self) { key in
                if let bill = period.bills[key] {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(key).fontWeight(.semibold)
                            Spacer()
                            if period.bills.count > 1 {
                                Text(amount(bill.total)).fontWeight(.medium)
                                    .fullValue(exactUSD(bill.total, detailed: true))
                            }
                        }.foregroundStyle(accent)
                        line("Regular input", bill.input)
                        if bill.reads.tokens > 0 { line("Cache reads", bill.reads) }
                        if bill.writes.tokens > 0 { line("Cache writes · 30 min", bill.writes) }
                        line("Output incl. reasoning", bill.output)
                    }.padding(12).background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func historyBreakdown(_ history: HistoryEstimate) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Recorded requests")
                Spacer()
                Text(usd(period.total)).monospacedDigit().fullValue(exactUSD(period.total))
            }
            HStack {
                Text("Estimated from account history")
                Spacer()
                Text(estimateUSD(history.cost, modeled: true)).monospacedDigit()
                    .fullValue("About " + exactUSD(history.cost))
            }
            let rate = history.ratePerMillion.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")).precision(.fractionLength(2...4)))
            Text(compactCount(history.tokens) + " tokens × " + rate + " per 1M")
                .fullValue(history.tokens.formatted() + " tokens at " + exactUSD(history.ratePerMillion, detailed: true) + " per million")
                .font(.callout)
            Text("Based on " + compactCount(history.sampleRequests) + " requests in the last 30 completed days. Earlier models and cache use may differ.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(12).background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Models and pricing").font(.headline)
                Spacer()
                Text(period.estimateLabel).font(.headline).fullValue(period.estimateDescription)
            }
            if let monthlyFee, period.hasEstimate {
                HStack {
                    Text("Monthly fee")
                    Spacer()
                    Text(usd(monthlyFee)).monospacedDigit()
                }.font(.callout).foregroundStyle(.secondary)
            }
            if let history = period.history { historyBreakdown(history) }
            if period.available {
                let unit = period.requests == 1 ? " priced request" : " priced requests"
                let dateAndRequests = range(period) + " · " + compactCount(period.requests) + unit
                let active = period.dayCount > 1 ? " · " + days(period.active.count) : ""
                Text(dateAndRequests + active)
                    .font(.callout).foregroundStyle(.secondary)
                    .fullValue(range(period) + " · " + period.requests.formatted() + unit + active)
                Picker("Group costs", selection: $byEffort) {
                    Text("By model").tag(false)
                    Text("By effort").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
                if byEffort ? period.efforts.count > 3 : period.bills.count > 1 {
                    ScrollView { VStack(spacing: 9) { rows }.padding(.trailing, 6) }
                        .frame(height: 310).id(byEffort)
                } else { rows }
                if byEffort {
                    Text("Higher effort can use more tokens. Reasoning is included at the output rate. Averages also depend on the model and task.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Standard rates unless Fast is confirmed. Long rates apply above 272K input tokens.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(range(period)).font(.callout).foregroundStyle(.secondary)
                Text(period.history == nil ? "No priced requests for these dates." : "Model and effort details are available for recorded requests only.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Link("How it’s calculated ↗", destination: URL(string: "https://github.com/shimoverse/codex-cost-lens/blob/main/docs/methodology.md")!)
                Spacer()
                Link("OpenAI prices ↗", destination: URL(string: "https://developers.openai.com/api/docs/pricing")!)
            }.font(.callout)
        }
    }
}

struct Panel: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject var meter: Meter
    @ObservedObject var navigation: PanelRouter
    @State var byEffort = false

    init(meter: Meter, navigation: PanelRouter, byEffort: Bool = false) {
        self.meter = meter
        self.navigation = navigation
        _byEffort = State(initialValue: byEffort)
    }

    private var selected: MenuPeriod? {
        get { navigation.path.selected }
        nonmutating set { navigation.path.selected = newValue }
    }
    private var showingActivity: Bool { navigation.path.page == .activity }
    private var showingWork: Bool { navigation.path.page == .work }
    private var workScope: ComparisonScope? {
        guard meter.periods.indices.contains(index) else { return nil }
        return ComparisonScope(period: meter.periods[index], account: meter.account?.syncID)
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
            Allowance(meter: meter, now: snap.date)
            #else
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Allowance(meter: meter, now: context.date)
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
            Divider()
            Button { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .pricing); navigation.path.open(.pricing) } label: {
                HStack {
                    Text("Models and pricing").fontWeight(.medium)
                    Spacer()
                    if !p.available && p.history != nil {
                        Text("Estimate details").font(.callout).foregroundStyle(.secondary)
                    } else {
                        let unit = p.requests == 1 ? " request" : " requests"
                        Text(compactCount(p.requests) + unit).font(.callout).foregroundStyle(.secondary)
                            .fullValue(p.requests.formatted() + unit)
                    }
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { navigation.path.open(.work) } label: {
                HStack {
                    Text("Projects and chats").fontWeight(.medium)
                    Spacer()
                    Text("This Mac").font(.callout).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .comparison); navigation.path.open(.comparison) } label: {
                HStack {
                    Text("Compare API costs").fontWeight(.medium)
                    Spacer()
                    Text("Fast, chat & extras").font(.callout).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if meter.online {
                Button { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .accountActivity); navigation.path.open(.activity) } label: {
                    HStack {
                        Text("ChatGPT account activity").fontWeight(.medium)
                        Spacer()
                        Text("Daily tokens").font(.callout).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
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
            .onChange(of: workScope) { navigation.path.work = WorkNavigation() }
            .onChange(of: meter.cloud.signedIn) { navigation.path.work = WorkNavigation() }
            .onChange(of: byEffort) { if byEffort { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .effort) } }
    }

    @ViewBuilder private var page: some View {
        switch navigation.path.page {
        case .plan:
            Setup(meter: meter, back: { navigation.path.back() },
                  close: { navigation.path.finishPlan() })
        case .welcome, .sync:
            SyncChoices(meter: meter, sync: meter.sync, cloud: meter.cloud,
                        firstRun: navigation.path.page == .welcome, showPlan: openPlan, close: leaveSync)
        case .comparison:
            ComparisonScreen(meter: meter, selection: selection, back: { navigation.path.back() })
        case .privacy:
            VStack(alignment: .leading, spacing: 14) {
                BackButton { navigation.path.back() }
                Text("Privacy on this Mac").font(.headline)
                AnalyticsConsent()
                Text("You can sync Macs without sharing analytics.").font(.callout)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        case .overview, .pricing, .activity, .work:
            #if RENDER
            content(at: meter.snapshot?.date ?? Date())
            #else
            if showingActivity {
                TimelineView(.periodic(from: .now, by: 1)) { context in content(at: context.date) }
            } else {
                content(at: Date())
            }
            #endif
        }
    }

    private func content(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if showingWork {
                    Button { navigation.path.back() } label: {
                        Label(navigation.path.work.projectID == nil ? "Overview" : "Projects",
                              systemImage: "chevron.left")
                            .font(.callout.weight(.medium)).padding(.vertical, 3).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(accent)
                    Spacer()
                    if meter.periods.indices.contains(index) {
                        Text(range(meter.periods[index])).font(.callout).foregroundStyle(.secondary)
                    }
                } else if showingActivity || navigation.path.page == .pricing {
                    BackButton { navigation.path.back() }
                    Spacer()
                } else {
                    CostLensTitle()
                    Spacer()
                    Button(meter.cloud.committed ? "Google sync" : meter.linked.map { "\($0.sources.count + 1) Macs" } ?? "Sync Macs", action: openSync)
                        .controlSize(.small)
                    if meter.canEditPlan {
                        Button(meter.plan == nil ? "Set up plan" : "Edit plan", action: openPlan).controlSize(.small)
                    }
                }
            }
            if let snap = meter.snapshot, meter.periods.count == 6 {
                if showingWork {
                    let verifying = meter.online && meter.checking
                    if meter.online && (meter.account?.fresh(now) != true || meter.account?.syncID == nil) {
                        if verifying {
                            Text("Checking account…").foregroundStyle(.secondary)
                        } else {
                            Text("Check your Codex account and workspace to see local chats.")
                            Button("Try again") { meter.reload() }
                        }
                    } else {
                        // Keep the layout and search field alive during a routine refresh.
                        // Names stay hidden until the account check finishes.
                        ProjectDetails(period: meter.periods[index], path: $navigation.path)
                            .id(workScope)
                            .opacity(verifying ? 0 : 1)
                            .accessibilityHidden(verifying)
                            .allowsHitTesting(!verifying)
                            .overlay { if verifying { Text("Checking account…").foregroundStyle(.secondary) } }
                    }
                } else if showingActivity {
                    ActivityDetails(meter: meter, period: meter.periods[index], now: now)
                } else if navigation.path.page == .pricing {
                    PricingDetails(period: meter.periods[index],
                                   monthlyFee: selection.isCycle ? meter.plan?.price : nil,
                                   byEffort: $byEffort)
                } else { summary(snap, meter.periods) }
            } else { Text("Checking local usage…").padding(.vertical, 12) }
            Divider()
            HStack {
                Button { meter.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).disabled(meter.loading || meter.checking || (showingActivity && meter.checkingActivity)).accessibilityLabel("Refresh now")
                if showingActivity {
                    if let activity = meter.visibleActivity(at: now) {
                        let day = Calendar.billing.isDate(activity.checked, inSameDayAs: now)
                            ? "" : stamp(activity.checked) + " at "
                        Text("Account checked " + day + time(activity.checked)).foregroundStyle(.secondary)
                    }
                } else if let snap = meter.snapshot {
                    Text(meter.loading ? "Scanning…" : "Local scan " + time(snap.date)).foregroundStyle(.secondary)
                }
                Spacer()
                #if FIREBASE_ANALYTICS
                if navigation.path.page == .overview {
                    Button("Privacy") { navigation.path.open(.privacy) }.buttonStyle(.plain)
                    Divider().frame(height: 12)
                }
                #endif
                Button("Quit") { NSApplication.shared.terminate(nil) }.buttonStyle(.plain)
            }.font(.callout)
        }.padding(18).frame(width: panelWidth)
    }
}

struct MenuQuotaLabel: View {
    let quota: QuotaDisplay

    // A terminal prompt cut out of a chat bubble. The menu bar supplies the tint.
    static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 19, height: 18), flipped: true) { _ in
            let bubble = NSBezierPath()
            bubble.move(to: NSPoint(x: 9.5, y: 1))
            bubble.curve(to: NSPoint(x: 19, y: 8.25),
                         controlPoint1: NSPoint(x: 15, y: 1), controlPoint2: NSPoint(x: 19, y: 4))
            bubble.curve(to: NSPoint(x: 7, y: 15.25),
                         controlPoint1: NSPoint(x: 19, y: 13), controlPoint2: NSPoint(x: 13, y: 16.5))
            bubble.curve(to: NSPoint(x: 2.25, y: 17),
                         controlPoint1: NSPoint(x: 5.5, y: 16.5), controlPoint2: NSPoint(x: 3.75, y: 17))
            bubble.curve(to: NSPoint(x: 3, y: 13.5),
                         controlPoint1: NSPoint(x: 2, y: 17), controlPoint2: NSPoint(x: 3.5, y: 15))
            bubble.curve(to: NSPoint(x: 0, y: 8.25),
                         controlPoint1: NSPoint(x: 1, y: 12.25), controlPoint2: NSPoint(x: 0, y: 10.5))
            bubble.curve(to: NSPoint(x: 9.5, y: 1),
                         controlPoint1: NSPoint(x: 0, y: 4), controlPoint2: NSPoint(x: 4, y: 1))
            bubble.close()
            NSColor.black.setFill()
            bubble.fill()
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setBlendMode(.clear)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineWidth(1.7)
            context.addLines(between: [CGPoint(x: 5.5, y: 5.5), CGPoint(x: 8.25, y: 8.25),
                                       CGPoint(x: 5.5, y: 11)])
            context.move(to: CGPoint(x: 10.5, y: 11))
            context.addLine(to: CGPoint(x: 14, y: 11))
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }()

    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: Self.icon).renderingMode(.template)
            Text(quota.title).monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quota.accessibility)
        .help(quota.accessibility)
    }
}

struct ComparisonScreen: View {
    @ObservedObject var meter: Meter
    let selection: MenuPeriod
    var back: () -> Void = {}
    var body: some View {
        let index = MenuPeriod.selection(selection, plan: meter.plan).rawValue
        VStack(alignment: .leading, spacing: 12) {
            BackButton(action: back)
            if meter.periods.indices.contains(index) {
                let period = meter.periods[index]
                ComparisonView(period: period, mode: meter.mode)
                    .id(ComparisonScope(period: period, account: meter.account?.syncID))
            } else {
                Text("Checking local usage…")
            }
        }.padding(18).frame(width: panelWidth)
    }
}

@MainActor final class PanelRouter: ObservableObject {
    @Published var path: PanelNavigation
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
        title = "Cost Lens"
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
            router.path.escape()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // A field editor can otherwise swallow Escape or restore an old search.
        if router.path.page == .work, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            cancelOperation(nil)
            return true
        }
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
            if self.router.path.page == .plan || self.router.path.page == .comparison {
                // Users can follow the billing/export links and come back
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
    private var updates: AnyCancellable?
    private var selected: MenuPeriod?

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProductAnalytics.shared.start()
        if let button = item.button {
            button.image = MenuQuotaLabel.icon
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            button.target = self
            button.action = #selector(toggle)
        }
        updates = meter.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.updateLabel() }
        updateLabel()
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
            else { window.makeKeyAndOrderFront(nil) }
        } else { present(.overview) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window { window.makeKeyAndOrderFront(nil) }
        else { present(.overview) }
        return false
    }

    private func present(_ page: PanelNavigation.Page) {
        guard window == nil, let screen = item.button?.window?.screen ?? NSScreen.main else { return }
        let rect = item.button?.window?.frame
        let anchor = rect.flatMap { $0.intersects(screen.frame) ? $0 : nil }
        let router = PanelRouter(page, selected: selected)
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
        if meter.online { meter.refreshAccount(force: true) }
    }
}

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
