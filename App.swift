import AppKit
import SwiftUI
import UniformTypeIdentifiers

func usd(_ value: Double, whole: Bool = false) -> String {
    if value > 0 && value < 0.005 { return "<$0.01" }
    return value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
        .precision(.fractionLength(whole ? 0 : 2)))
}

func stamp(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
func range(_ p: Period) -> String { stamp(p.from) + " – " + stamp(p.lastDay) }
func days(_ n: Int) -> String { "\(n) active " + (n == 1 ? "day" : "days") }
let accent = Color(red: 0.02, green: 0.48, blue: 0.46)

@MainActor final class Meter: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var periods: [Period] = []
    @Published var plan: Plan?
    @Published var loading = false
    @Published var checking = false
    @Published var account: AccountStatus?
    @Published var resetDates: [Date] = []
    @Published var readFailed = false
    @Published var online: Bool
    private let scanner = Scanner()
    private let queue = DispatchQueue(label: "local.costlens.scan", qos: .utility)
    private var timer: Timer?
    private var generation = 0
    private var log: ResetLog?

    init(start: Bool = true) {
        plan = start ? Plan.load() : nil
        online = start && UserDefaults.standard.bool(forKey: "online")
        if start {
            reload()
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.reload(force: false) }
            }
            timer?.tolerance = 5
        }
    }

    func configure(_ value: Plan?, live: Bool) {
        value?.save()
        plan = value
        online = live
        UserDefaults.standard.set(live, forKey: "online")
        UserDefaults.standard.set(true, forKey: "seenSetup")
        generation += 1
        checking = false
        readFailed = false
        if !live { account = nil; log = nil; resetDates = [] }
        rebuild()
        reload()
    }

    func rebuild() {
        // With no saved plan only the two rolling windows are displayed.
        periods = snapshot?.windows(plan?.day ?? 1) ?? []
    }

    func saveDates(_ dates: [Date]) {
        guard let log else { return }
        log.store(dates)
        resetDates = log.recent()
    }

    func refreshAccount(force: Bool) {
        guard online && !checking else { return }
        if !force, let checked = account?.checked, Date().timeIntervalSince(checked) < 110 { return }
        checking = true
        let request = generation
        DispatchQueue.global(qos: .utility).async {
            let status = try? AccountReader.read()
            DispatchQueue.main.async { [weak self] in
                guard let self, request == self.generation else { return }
                self.checking = false
                self.readFailed = status == nil
                self.account = status
                self.log = status?.scope.map { ResetLog(scope: $0) }
                self.resetDates = self.log?.recent() ?? []
            }
        }
    }

    func reload(force: Bool = true) {
        refreshAccount(force: force)
        guard !loading else { return }
        loading = true
        queue.async { [scanner] in
            let result = scanner.scan()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snapshot = result
                self.rebuild()
                self.loading = false
            }
        }
    }

    var title: String {
        guard periods.count == 6 else {return "API …"}
        let p = periods[plan == nil ? 4 : 0]
        let caution = (snapshot?.issues ?? 0) > 0 || p.unknown > 0
        let name = plan == nil ? "30d " : "API "
        return name + (p.available ? "≈" + usd(p.total, whole: p.total >= 100) : "—") + (caution ? " *" : "")
    }
}

struct Setup: View {
    @ObservedObject var meter: Meter
    var close: () -> Void
    @State private var fee: String
    @State private var day: Int
    @State private var live: Bool
    @State private var reading = false
    @State private var invoiceMessage: String?

    init(meter: Meter, close: @escaping () -> Void) {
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
                    let period = Snapshot(date: meter.snapshot?.date ?? Date()).windows(day)[0]
                    Text(range(period) + "  ·  \(period.dayCount) days").font(.headline)
                    Text("Next renewal " + stamp(period.to) + (day >= 29 ? ". Short months use the last available day." : "."))
                    Text("API estimates cover Work and Codex on this Mac.")
                } else {
                    Text("Unsure of your renewal day?").fontWeight(.medium)
                    Text("Use the last 30 days for now. You can set up your plan later from the menu bar.")
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            Toggle("Check allowance and resets with Codex", isOn: $live)
            Text("Weekly resets are separate from your monthly bill. Cost Lens reads limits through Codex and never uses a reset.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Button(meter.plan == nil ? "Use last 30 days" : "Cancel") {
                    if meter.plan == nil { meter.configure(nil, live: live) }
                    close()
                }
                Spacer()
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
                if let reading, reading.valid(at: now) {
                    Text(reading.remaining.formatted(.number.precision(.fractionLength(0...1))) + "% left")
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

struct Panel: View {
    @ObservedObject var meter: Meter
    var showSetup: () -> Void
    @State private var history = false
    @State private var details = false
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
                Text(index == 5 ? stamp(snap.date) : range(p) + " · \(p.dayCount) days").foregroundStyle(.secondary)
            }
            HStack(alignment: .lastTextBaseline) {
                Text(p.available ? usd(p.total) : "—").font(.system(size: 31, weight: .semibold, design: .rounded))
                Text("API estimate on this Mac").foregroundStyle(.secondary).font(.callout)
            }
            if !p.available {
                Text("No priced local records in this period.").foregroundStyle(.secondary)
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
                    Image(systemName: details ? "chevron.up" : "chevron.down").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if details {
                ForEach(p.models.keys.sorted(), id: \.self) { name in
                    HStack { Text(name); Spacer(); Text(usd(p.models[name] ?? 0)) }.font(.caption)
                }
                Text("Standard rates from December 2026. Includes cache and long requests. Excludes speed upgrades and extra tool charges.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Work and Codex logs on this Mac only. Regular ChatGPT chats, Hermes and other devices aren’t added automatically.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Allowance(meter: meter, now: snap.date) { history = true }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Cost Lens", systemImage: "chart.bar.fill").font(.headline).foregroundStyle(accent)
                Spacer()
                if history { Button("Done") { history = false } }
                else { Button(meter.plan == nil ? "Set up plan" : "Edit plan", action: showSetup).controlSize(.small) }
            }
            if history { ResetHistory(meter: meter) }
            else if let snap = meter.snapshot, meter.periods.count == 6 {
                if details {
                    ScrollView { summary(snap, meter.periods) }.frame(height: 490)
                } else { summary(snap, meter.periods) }
            } else { Text("Checking local usage…").padding(.vertical, 12) }
            Divider()
            HStack {
                Button { meter.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).disabled(meter.loading || meter.checking).accessibilityLabel("Refresh now")
                if let snap = meter.snapshot {
                    Text(meter.loading ? "Scanning…" : "Local scan " + time(snap.date)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }.buttonStyle(.plain)
            }.font(.callout)
        }.padding(18).frame(width: 368)
            .onChange(of: meter.plan) { selected = nil }
            .onAppear { if meter.online { meter.refreshAccount(force: true) } }
    }
}

#if !RENDER
@MainActor final class Controller: NSObject, NSApplicationDelegate {
    let meter = Meter()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if meter.plan == nil && !UserDefaults.standard.bool(forKey: "seenSetup") { showSetup() }
    }

    func showSetup() {
        if let window, window.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let form = Setup(meter: meter) { [weak self] in self?.window?.close() }
        let host = NSHostingController(rootView: form)
        let sheet = NSWindow(contentViewController: host)
        sheet.styleMask = [.titled, .closable]
        sheet.title = "Cost Lens"
        sheet.isReleasedWhenClosed = false
        sheet.center()
        window = sheet
        NSApp.activate(ignoringOtherApps: true)
        sheet.makeKeyAndOrderFront(nil)
    }
}
@main struct CostLens: App {
    @NSApplicationDelegateAdaptor(Controller.self) var controller
    var body: some Scene {
        MenuBarExtra {
            Panel(meter: controller.meter) { controller.showSetup() }
        } label: { BarTitle(meter: controller.meter) }.menuBarExtraStyle(.window)
    }
}
struct BarTitle: View {
    @ObservedObject var meter: Meter
    var body: some View { Text(meter.title).monospacedDigit().accessibilityLabel("Cost Lens " + meter.title) }
}
#endif
