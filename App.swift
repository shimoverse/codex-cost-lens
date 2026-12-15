import AppKit
import SwiftUI
import UniformTypeIdentifiers

func usd(_ value: Double, whole: Bool = false) -> String {
    if value > 0 && value < 0.005 { return "<$0.01" }
    return value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
        .precision(.fractionLength(whole ? 0 : 2)))
}

func stamp(_ date: Date, calendar: Calendar = .billing) -> String {
    var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
    format.timeZone = calendar.timeZone
    return date.formatted(format)
}
func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
func range(_ p: Period) -> String { stamp(p.from, calendar:p.calendar) + " – " + stamp(p.lastDay, calendar:p.calendar) }
func days(_ n: Int) -> String { "\(n) active " + (n == 1 ? "day" : "days") }
let accent = Color(red: 0.02, green: 0.48, blue: 0.46)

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
    @Published var resetDates: [Date] = []
    @Published var readFailed = false
    @Published var online: Bool
    let sync: LocalSync
    private var localSnapshot: Snapshot?
    private var localPlan: Plan?
    private var atReset: Timer?
    private let scanner = Scanner()
    private let queue = DispatchQueue(label: "local.costlens.scan", qos: .utility)
    private var timer: Timer?
    private var generation = 0
    private var log: ResetLog?

    init(start: Bool = true) {
        sync = LocalSync(load: start)
        localPlan = start ? Plan.load() : nil
        plan = localPlan
        online = start && UserDefaults.standard.bool(forKey: "online")
        if start {
            sync.changed = { [weak self] in self?.presentTotals() }
            reload()
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.reload(force: false) }
            }
            timer?.tolerance = 5
        }
    }

    func configure(_ value: Plan?, live: Bool) {
        if let value { value.save(); localPlan = value }
        online = live
        UserDefaults.standard.set(live, forKey: "online")
        UserDefaults.standard.set(true, forKey: "seenSetup")
        generation += 1
        clearActivity()
        checking = false
        readFailed = false
        if !live { account = nil; log = nil; resetDates = []; atReset?.invalidate() }
        updateSync()
        reload()
    }

    var linked: SyncState? { sync.combined == nil ? nil : sync.active }

    private func updateSync() {
        let active = online && account?.fresh(Date()) == true ? account : nil
        sync.update(scope: active?.syncID, snapshot: localSnapshot, plan: localPlan,
                    checked: active?.checked ?? .distantPast)
        presentTotals()
    }

    private func presentTotals() {
        if let linked {
            snapshot = sync.combined
            plan = linked.hosting ? localPlan : linked.plan
        } else {
            snapshot = localSnapshot
            plan = localPlan
        }
        rebuild()
    }

    func rebuild() {
        // With no saved plan only the two rolling windows are displayed.
        periods = snapshot?.windows(plan?.day ?? 1, calendar:linked?.calendar ?? .billing) ?? []
    }

    func saveDates(_ dates: [Date]) {
        guard let log else { return }
        log.store(dates)
        resetDates = log.recent()
    }

    private func clearActivity() {
        activityRequest += 1
        lastActivityCheck = .distantPast
        checkingActivity = false
        activity = nil
    }

    private func refreshActivity(_ scope: String, force: Bool) {
        guard !checkingActivity, force || Date().timeIntervalSince(lastActivityCheck) >= 900 else { return }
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
                self.activity = report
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
                self.account = status
                if let scope = status?.syncID { self.refreshActivity(scope, force: refreshHistory) }
                self.atReset?.invalidate()
                if let deadline = status?.weekly?.resets {
                    self.atReset = Timer.scheduledTimer(withTimeInterval: max(0.5, deadline.timeIntervalSinceNow + 0.5),
                                                        repeats: false) { [weak self] _ in
                        Task { @MainActor in self?.refreshAccount(force:true) }
                    }
                }
                self.updateSync()
                self.log = status?.scope.map { ResetLog(scope: $0) }
                self.resetDates = self.log?.recent() ?? []
            }
        }
    }

    func reload(force: Bool = true) {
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
                self.updateSync()
                self.loading = false
            }
        }
    }

    func quota(at now: Date) -> QuotaDisplay {
        QuotaDisplay(online: online, checking: checking, report: account, now: now)
    }

}

struct Setup: View {
    @ObservedObject var meter: Meter
    var close: () -> Void
    var join: (() -> Void)?
    @State private var fee: String
    @State private var day: Int
    @State private var live: Bool
    @State private var reading = false
    @State private var invoiceMessage: String?

    init(meter: Meter, join: (() -> Void)? = nil, close: @escaping () -> Void) {
        self.join = join
        self.meter = meter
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
                Label("Cost Lens", systemImage: "chart.bar.fill").foregroundStyle(accent).font(.headline)
                Spacer()
                Link(destination: URL(string: "https://chatgpt.com/#settings/Billing")!) {
                    Label("Open ChatGPT billing", systemImage: "arrow.up.right.square")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("When does your ChatGPT plan renew?").font(.title2.bold())
                Text("For a March 18 renewal, choose Day 18. Cost Lens tracks each monthly cycle automatically.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Button(reading ? "Reading…" : "Read invoice PDF…", action: readInvoice)
                Text(invoiceMessage ?? "Fill in the day from your current ChatGPT invoice. The PDF stays on your Mac.")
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
            VStack(alignment: .leading, spacing: 5) {
                if day > 0 {
                    let period = Snapshot(date: meter.snapshot?.date ?? Date()).windows(day,calendar:meter.linked?.calendar ?? .billing)[0]
                    Text(range(period) + "  ·  \(period.dayCount) days").font(.headline)
                    Text("Next renewal " + stamp(period.to,calendar:period.calendar) + (day >= 29 ? ". Short months use the last available day." : "."))
                    Text("API estimates cover Work and Codex on this Mac.")
                } else {
                    Text("Unsure of your renewal day?").fontWeight(.medium)
                    Text("Use the last 30 days for now. You can set up your plan later from the menu bar.")
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            Toggle("Show weekly allowance left in the menu bar", isOn: $live)
            Text("Uses your Codex sign-in for limits, resets and daily token totals. Click the percentage to see API estimates. Off shows a dash.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Button(meter.plan == nil ? "Use last 30 days" : "Cancel") {
                    if meter.plan == nil { meter.configure(nil, live: live) }
                    close()
                }
                Spacer()
                if let join, meter.plan == nil && meter.sync.state == nil {
                    Button("Enter sync code") { if live { meter.configure(nil,live:true) }; join() }
                }
                Button("Save plan") {
                    guard let valid else { return }
                    meter.configure(valid, live: live)
                    close()
                }.disabled(valid == nil).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.disabled(reading).padding(22).frame(width: 422)
    }
}

struct ResetHistory: View {
    @ObservedObject var meter: Meter
    @State private var entry = Date()
    var body: some View {
        let now = Date()
        let first = Calendar.billing.date(byAdding: .day, value: -29, to: Calendar.billing.startOfDay(for: now))!
        VStack(alignment: .leading, spacing: 12) {
            Text("Saved resets used").font(.title3.weight(.semibold))
            Text("Check ChatGPT Desktop → Settings → Usage & billing → Usage limit resets → History. Add each “Reset used” entry from the last 30 days.")
                .fixedSize(horizontal: false, vertical: true)
            Text("The available count comes from Codex. This log is manual and stays on your Mac. Adding an entry never uses a reset.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if meter.account?.scope != nil {
                HStack {
                    DatePicker("Used on", selection: $entry, in: first...now, displayedComponents: .date)
                    Spacer()
                    Button("Add entry") {
                        meter.saveDates(meter.resetDates + [Calendar.billing.startOfDay(for: entry)])
                    }.buttonStyle(.borderedProminent)
                }
                Divider()
                Text(meter.resetDates.isEmpty ? "No entries yet" : "\(meter.resetDates.count) logged in the last 30 days")
                    .font(.headline)
                if !meter.resetDates.isEmpty {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(Array(meter.resetDates.enumerated()), id: \.offset) { index, date in
                                HStack {
                                    Text(date.formatted(date: .abbreviated, time: .omitted))
                                    Spacer()
                                    Button("Remove") {
                                        var dates = meter.resetDates
                                        if dates.indices.contains(index) { dates.remove(at: index); meter.saveDates(dates) }
                                    }.controlSize(.small)
                                }
                            }
                        }
                    }.frame(height: min(160, CGFloat(meter.resetDates.count) * 30))
                }
            } else {
                Text("Connect a signed-in Codex account to keep a separate log for each account.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct Allowance: View {
    @ObservedObject var meter: Meter
    let now: Date
    var showLog: () -> Void
    private var live: AccountStatus? {
        guard let report = meter.account, report.fresh(now) else { return nil }
        return report
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let reading = live?.weekly
            let saved = meter.snapshot?.weekly
            HStack {
                Text("Weekly allowance").font(.headline)
                Spacer()
                if let percent = meter.quota(at: now).percentage {
                    Text(percent + " left")
                        .fontWeight(.semibold).monospacedDigit()
                } else if meter.checking {
                    Text("Checking…").foregroundStyle(.secondary)
                } else {
                    Text(meter.online ? "Unavailable" : "Online check off").foregroundStyle(.secondary)
                }
            }
            if let reading, reading.valid(at: now) {
                Text("Codex at " + time(reading.recorded) + " · Resets " + stamp(reading.resets) + " at " + time(reading.resets))
                    .font(.caption).foregroundStyle(.secondary)
            } else if let saved, saved.valid(at: now) {
                Text("Last local record · " + saved.remaining.formatted() + "% left on " + stamp(saved.recorded) + " at " + time(saved.recorded))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if meter.online && meter.readFailed {
                Text("Check your Codex sign-in, then refresh.").font(.caption).foregroundStyle(.orange)
            }
            if meter.online {
                HStack {
                    Text("Saved resets")
                    Spacer()
                    if let n = live?.available {
                        Text("\(n) available").fontWeight(.medium)
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
                if let expiry = live?.nextExpiry, expiry > now {
                    Text("Reported expiry · " + stamp(expiry) + " at " + time(expiry)).font(.caption).foregroundStyle(.secondary)
                }
                Button(action: showLog) {
                    HStack {
                        Text("Used · last 30 days")
                        Spacer()
                        Text(meter.resetDates.isEmpty ? "Log usage" : "\(meter.resetDates.count) logged")
                        Image(systemName: "chevron.right").font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
            }
            Button("Open ChatGPT usage ↗") { NSWorkspace.shared.open(URL(string: "https://chatgpt.com/settings/usage")!) }
                .buttonStyle(.plain).foregroundStyle(Color.accentColor).font(.callout)
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct ActivityDetails: View {
    @ObservedObject var meter: Meter
    let snapshot: Snapshot
    let period: Period
    let now: Date

    private func line(_ name: String, _ value: Int64) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value.formatted()).monospacedDigit()
        }
    }

    private func result(_ report: AccountActivity.Comparison) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Reported through " + stamp(report.latest, calendar: period.calendar) +
                 " · \(report.days) " + (report.days == 1 ? "day" : "days") + " with data")
                .font(.callout).foregroundStyle(.secondary)
            line("Account tokens", report.reported)
            line("Matched tokens", report.recorded)
            if report.reported > 0, report.matchedFraction <= 1 {
                HStack {
                    Text("Matched share")
                    Spacer()
                    Text(report.matchedFraction.formatted(.percent.precision(.fractionLength(0...1))))
                }
                ProgressView(value: report.matchedFraction).tint(accent)
            }
            Divider()
            if report.difference > 0 {
                line("Difference", report.difference).fontWeight(.semibold)
                if let value = report.scenario {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Rough estimate for the difference").font(.callout.weight(.medium))
                        Text("≈ " + usd(value)).font(.system(size: 25, weight: .semibold, design: .rounded))
                        Text("Assumes the same mix of models, input, cache and output as your matched records. Kept separate from the API estimate.")
                            .font(.callout)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    Text(report.difference > report.recorded
                         ? "No dollar estimate. Less than half of the reported tokens have matching records."
                         : "No dollar estimate. Some records are missing or unverified.")
                }
            } else if report.difference < 0 {
                Text("Recorded tokens exceed the account report. Reporting delays or different day boundaries can cause this.")
            } else {
                Text("The token counts match for the reported dates.")
            }
            if snapshot.issues > 0 || report.incomplete {
                Text("Some usage records were skipped. Missing records can increase the difference.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("Only dates OpenAI reported are compared. Totals may lag or use different day boundaries. They don’t identify individual chats or devices.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Account activity").font(.title3.weight(.semibold))
            Text(range(period)).foregroundStyle(.secondary)
            if !meter.online {
                Text("Enable weekly checks to see account activity.")
            } else if let account = meter.account, account.fresh(now), let scope = account.syncID,
                      let activity = meter.activity, activity.scope == scope {
                if let comparison = activity.compare(snapshot, period: period, activeScope: scope,
                                                     paired: meter.linked?.owner == scope) {
                    result(comparison)
                } else {
                    Text("No account totals reported for these dates yet. Daily reports can lag. Try Last 30 days.")
                }
            } else if meter.checking || meter.checkingActivity {
                Text("Checking account activity…")
            } else {
                Text("Daily activity unavailable. Check your Codex sign-in and refresh. Some accounts or clients only report limits.")
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct PricingDetails: View {
    let period: Period
    let partial: Bool
    @Binding var byEffort: Bool

    private func amount(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(2...8)))
    }

    private func line(_ title: String, _ item: TokenBill.Line) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(amount(item.cost)).monospacedDigit()
            }
            Text(item.tokens.formatted() + " × " + amount(item.rate) + " / 1M tokens")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.callout)
    }

    private func effortCard(_ level: ReasoningEffort, _ usage: EffortUsage) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(level.title).fontWeight(.semibold)
                Spacer()
                Text(amount(usage.total)).fontWeight(.medium).monospacedDigit()
            }.foregroundStyle(accent)
            let count = usage.requests.formatted() + (usage.requests == 1 ? " request" : " requests")
            let average = usage.total / Double(usage.requests)
            Text(count + " · " + (average < 0.01 ? amount(average) : usd(average)) + " avg. per request")
                .font(.callout)
            if usage.reported > 0 {
                Text(usage.reasoningTokens.formatted() + (usage.reasoningTokens == 1 ? " reasoning token" : " reasoning tokens") + " · " + amount(usage.reasoningCost) + " included")
                    .font(.callout).foregroundStyle(.secondary)
                if usage.reported < usage.requests {
                    Text("Reasoning reported for \(usage.reported) of \(usage.requests) requests.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Reasoning token count unavailable").font(.callout).foregroundStyle(.secondary)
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
                            Text(amount(bill.total)).fontWeight(.medium)
                        }.foregroundStyle(accent)
                        line("Regular input", bill.input)
                        line("Cache reads", bill.reads)
                        line("Cache writes · 30 min", bill.writes)
                        line("Output incl. reasoning", bill.output)
                    }.padding(12).background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Models and pricing").font(.headline)
                Spacer()
                Text(period.available ? usd(period.total) : "—").font(.headline)
            }
            Text(range(period) + " · " + String(period.requests) + (period.requests == 1 ? " priced request" : " priced requests"))
                .font(.callout).foregroundStyle(.secondary)
            if partial || period.unknown > 0 {
                Text("Partial estimate. Some records were skipped.").font(.callout).foregroundStyle(.orange)
            }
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
                if period.efforts[.unreported] != nil {
                    Text("Unreported includes requests without a known effort setting.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Standard API prices · Dec 14, 2026. Long rates apply above 272,000 input tokens. Reasoning counts once. Extra tools and speed upgrades are excluded.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
    @ObservedObject var meter: Meter
    var showSync: () -> Void = {}
    var showSetup: () -> Void
    @State private var history = false
    @State var showingActivity = false
    @State var details = false
    @State var byEffort = false
    @State private var selected: Int?
    var index: Int { selected ?? (meter.plan == nil ? 4 : 0) }

    func row(_ label: String, _ p: Period, _ number: Int) -> some View {
        Button { selected = number } label: {
            HStack {
                Text(label).fontWeight(index == number ? .semibold : .regular)
                Spacer()
                if p.available && number < 5 { Text(days(p.active.count)).foregroundStyle(.secondary).font(.caption) }
                Text(p.available ? usd(p.total) + (p.unknown > 0 ? "*" : "") : "—")
                    .monospacedDigit().frame(minWidth: 65, alignment: .trailing)
            }.padding(.vertical, 5).padding(.horizontal, 7)
                .background(index == number ? accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    func summary(_ snap: Snapshot, _ periods: [Period]) -> some View {
        let p = periods[index]
        let showCycle = meter.plan != nil && index < 4
        let heading = index == 0 ? "This cycle so far" : (index == 4 ? "Last 30 days" : (index == 5 ? "Today" : "Past cycle"))
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(heading).fontWeight(.medium)
                Spacer()
                Text(index == 5 ? stamp(snap.date, calendar:p.calendar) : range(p) + " · \(p.dayCount) days").foregroundStyle(.secondary)
            }
            HStack(alignment: .lastTextBaseline) {
                Text(p.available ? usd(p.total) : "—").font(.system(size: 31, weight: .semibold, design: .rounded))
                Text(meter.linked.map { "API estimate · \($0.sources.count + 1) Macs" } ?? "API estimate on this Mac").foregroundStyle(.secondary).font(.callout)
            }
            if !p.available {
                Text("No priced records in this period.").foregroundStyle(.secondary)
            } else if showCycle, let fee = meter.plan?.price {
                GeometryReader { box in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.16))
                        Capsule().fill(accent).frame(width: box.size.width * min(1, p.total / fee))
                    }
                }.frame(height: 6).padding(.vertical, 2)
                HStack {
                    let diff = abs(p.total - fee)
                    Text(diff < 0.005 ? "At the monthly fee" : usd(diff) + (p.total > fee ? " above fee" : " below fee"))
                    Spacer()
                    Text(usd(fee, whole: fee.rounded() == fee) + " / month").foregroundStyle(.secondary)
                }.font(.callout)
            }
            Divider()
            VStack(spacing: 0) {
                if meter.plan != nil { row("This cycle", periods[0], 0) }
                row("Today", periods[5], 5)
                row("Last 30 days", periods[4], 4)
                if meter.plan != nil {
                    ForEach(1...3, id: \.self) { j in row(range(periods[j]), periods[j], j) }
                }
            }.padding(.horizontal, -7)
            if snap.issues > 0 || p.unknown > 0 {
                Text("Partial estimate. Some records could not be read or priced.").font(.caption).foregroundStyle(.orange)
            }
            Divider()
            Button { details.toggle() } label: {
                HStack {
                    Text("Models and pricing").fontWeight(.medium)
                    Spacer()
                    Text(String(p.requests) + (p.requests == 1 ? " request" : " requests")).font(.callout).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if meter.online {
                Button { showingActivity = true } label: {
                    HStack {
                        Text("Account activity").fontWeight(.medium)
                        Spacer()
                        Text("Compare tokens").font(.callout)
                        Image(systemName: "chevron.right").font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
            }
            if let state = meter.linked {
                let late = state.sources.contains { Date().timeIntervalSince($0.captured) > 240 }
                Text(late ? "A Mac hasn’t updated recently. Includes its last known usage." :
                        "Combined records · \(state.zone) · Chats without usage records are excluded.")
                    .font(.caption).foregroundStyle(late ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if meter.sync.state != nil {
                Text("Sync paused or updating. Showing this Mac only.").font(.caption).foregroundStyle(.orange)
            } else {
                Text(snap.events.contains(where: { $0.hermes }) ?
                    "Includes local Hermes records. Chats without usage records are excluded." :
                    "Work and Codex on this Mac. Chats without usage records are excluded.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            #if RENDER
            Allowance(meter: meter, now: snap.date) { history = true }
            #else
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Allowance(meter: meter, now: Date()) { history = true }
            }
            #endif
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Cost Lens", systemImage: "chart.bar.fill").font(.headline).foregroundStyle(accent)
                Spacer()
                if history || showingActivity || details {
                    Button("Done") { history = false; showingActivity = false; details = false }
                }
                else {
                    Button(meter.linked.map { "\($0.sources.count + 1) Macs" } ?? "Sync Macs", action:showSync)
                        .controlSize(.small)
                    if meter.sync.state?.hosting != false {
                        Button(meter.plan == nil ? "Set up plan" : "Edit plan", action: showSetup).controlSize(.small)
                    }
                }
            }
            if history { ResetHistory(meter: meter) }
            else if let snap = meter.snapshot, meter.periods.count == 6 {
                if showingActivity {
                    #if RENDER
                    ActivityDetails(meter: meter, snapshot: snap, period: meter.periods[index], now: snap.date)
                    #else
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        ActivityDetails(meter: meter, snapshot: snap, period: meter.periods[index], now: Date())
                    }
                    #endif
                } else if details {
                    PricingDetails(period: meter.periods[index], partial: snap.issues > 0, byEffort: $byEffort)
                } else { summary(snap, meter.periods) }
            } else { Text("Checking local usage…").padding(.vertical, 12) }
            Divider()
            HStack {
                Button { meter.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).disabled(meter.loading || meter.checking || (showingActivity && meter.checkingActivity)).accessibilityLabel("Refresh now")
                if let snap = meter.snapshot {
                    Text(meter.loading ? "Scanning…" : "Local scan " + time(snap.date)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }.buttonStyle(.plain)
            }.font(.callout)
        }.padding(18).frame(width: 368)
            .onChange(of: meter.plan) { selected = nil }
            #if !RENDER
            .onAppear { if meter.online { meter.refreshAccount(force: true) } }
            #endif
    }
}

struct MenuQuotaLabel: View {
    let quota: QuotaDisplay

    // A terminal prompt cut out of a chat bubble. The menu bar supplies the tint.
    private static let icon: NSImage = {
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

#if !RENDER
@MainActor final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let meter = Meter()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if meter.plan == nil && !UserDefaults.standard.bool(forKey: "seenSetup") { showSetup() }
    }

    private var syncWindow: NSWindow?

    func showSetup() {
        if let window, window.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let form = Setup(meter: meter, join: { [weak self] in
            self?.window?.close()
            self?.showSync(enter:true)
        }) { [weak self] in self?.window?.close() }
        window = present(form)
    }

    func showSync(enter: Bool = false) {
        if let syncWindow, syncWindow.isVisible {
            NSApp.activate(ignoringOtherApps:true)
            syncWindow.makeKeyAndOrderFront(nil)
            return
        }
        window?.close()
        let page = SyncView(meter:meter, sync:meter.sync, entering:enter) { [weak self] in
            self?.syncWindow?.close()
        }
        syncWindow = present(page)
        syncWindow?.delegate = self
        if meter.online { meter.refreshAccount(force: true) }
    }

    func windowWillClose(_ notification: Notification) {
        if meter.sync.pending { meter.sync.cancel() }
        syncWindow = nil
    }

    private func present<V: View>(_ view: V) -> NSWindow {
        let host = NSHostingController(rootView: view)
        let sheet = NSWindow(contentViewController: host)
        sheet.styleMask = [.titled, .closable]
        sheet.title = "Cost Lens"
        sheet.isReleasedWhenClosed = false
        sheet.center()
        NSApp.activate(ignoringOtherApps: true)
        sheet.makeKeyAndOrderFront(nil)
        return sheet
    }
}
@main struct CostLens: App {
    @NSApplicationDelegateAdaptor(Controller.self) var controller
    var body: some Scene {
        MenuBarExtra {
            Panel(meter: controller.meter, showSync: { controller.showSync() },
                  showSetup: { controller.showSetup() })
        } label: { BarTitle(meter: controller.meter) }.menuBarExtraStyle(.window)
    }
}
struct BarTitle: View {
    @ObservedObject var meter: Meter
    var body: some View {
        MenuQuotaLabel(quota: meter.quota(at: Date()))
    }
}
#endif
