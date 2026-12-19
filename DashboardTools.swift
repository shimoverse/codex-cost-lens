import SwiftUI
import AppKit

enum DashboardTool: String, CaseIterable, Identifiable {
    case pricing, comparison, activity, integrations

    var id: Self { self }

    var title: String {
        switch self {
        case .pricing: "Models and pricing"
        case .comparison: "Compare API costs"
        case .activity: "Account activity"
        case .integrations: "Hermes & OpenClaw"
        }
    }

    var symbol: String {
        switch self {
        case .pricing: "cpu"
        case .comparison: "arrow.left.arrow.right"
        case .activity: "waveform.path.ecg"
        case .integrations: "puzzlepiece.extension"
        }
    }

    var feature: ProductAnalytics.Feature? {
        switch self {
        case .pricing: .pricing
        case .comparison: .comparison
        case .activity: .accountActivity
        case .integrations: nil
        }
    }
}

struct DashboardTools: View {
    @ObservedObject var meter: Meter
    let period: Period
    let tool: DashboardTool
    var selection: MenuPeriod? = nil
    let comparison: ComparisonSession
    @Binding var byEffort: Bool

    var body: some View {
        ScrollView {
            Group {
                switch tool {
                case .pricing:
                    PricingDetails(period: period, monthlyFee: selection?.isCycle == true ? meter.plan?.price : nil,
                                   byEffort: $byEffort)
                case .comparison:
                    ComparisonView(period: period, mode: meter.mode, session: comparison)
                case .integrations:
                    AgentUsage(meter: meter, tracker: meter.openClaw, sync: meter.sync,
                               cloud: meter.cloud, period: period)
                case .activity:
                    #if RENDER
                    ActivityDetails(meter: meter, period: period, now: meter.snapshot?.date ?? Date())
                    #else
                    ActivityDetails(meter: meter, period: period, now: Date())
                    #endif
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Cancel any in-flight export when the tool, account or date range changes.
        .id(ComparisonScope(period: period, account: meter.account?.syncID))
        .onAppear {
            if let feature = tool.feature { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: feature) }
        }
        .onChange(of: byEffort) {
            if byEffort { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .effort) }
        }
    }
}

@MainActor private struct AgentUsage: View {
    @ObservedObject var meter: Meter
    @ObservedObject var tracker: OpenClawTracker
    @ObservedObject var sync: LocalSync
    @ObservedObject var cloud: CloudSync
    let period: Period
    @State private var hermes = false
    @State private var allDays = false

    @State private var invalidCommand = false

    private func chooseCommand() {
        let panel = NSOpenPanel()
        panel.title = "Choose your OpenClaw command"
        panel.message = "Select the trusted executable named openclaw. Use ⇧⌘G to enter its path."
        panel.prompt = "Choose"
        panel.resolvesAliases = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard OpenClawGateway.isExecutable(url) else { invalidCommand = true; return }
        tracker.select(url, calendar: meter.agentCalendar)
    }

    private var canShare: Bool {
        cloud.committed ? cloud.matched && cloud.signedIn && !cloud.paused : sync.active != nil
    }

    private var sharing: Binding<Bool> {
        Binding(get: { cloud.committed ? cloud.includeOpenClaw : sync.state?.includeOpenClaw == true },
                set: { value in
                    if cloud.committed { cloud.setOpenClaw(value) }
                    else { sync.includeOpenClaw(value) }
                })
    }

    private var hermesSync: Binding<Bool>? {
        guard canShare else { return nil }
        return Binding(get: { cloud.committed ? cloud.includeHermes : sync.active?.includeHermes == true },
                       set: { if cloud.committed { cloud.setHermes($0) } else { sync.includeHermes($0) } })
    }

    private var tracking: Binding<Bool> {
        Binding(get: { tracker.enabled }, set: { enabled in
            tracker.setEnabled(enabled, calendar: meter.agentCalendar)
            if !enabled && sharing.wrappedValue { sharing.wrappedValue = false }
        })
    }

    private func breakdown(_ days: [OpenClawDay]) -> some View {
        let peak = days.map(\.cost).max() ?? 1
        let total = days.reduce(0) { $0 + $1.cost }
        let tokens = days.reduce(0) { $0 + $1.tokens }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(usd(total)).font(.system(size: 25, weight: .semibold)).help(exactUSD(total, detailed: true))
                Text(compactCount(tokens) + " tokens").help(tokens.formatted() + " tokens")
                Spacer()
                Text(String(days.count) + (days.count == 1 ? " active day" : " active days")).foregroundStyle(.secondary)
            }
            ForEach(days.prefix(allDays ? days.count : 5), id: \.date) { row in
                HStack(spacing: 14) {
                    Text(stamp(row.date, calendar: period.calendar)).frame(width: 60, alignment: .leading)
                    GeometryReader { g in
                        Capsule().fill(accent.opacity(0.12))
                            .overlay(alignment: .leading) {
                                Capsule().fill(accent).frame(width: max(3, g.size.width * row.cost / peak))
                            }
                    }.frame(height: 8).accessibilityHidden(true)
                    Text(compactCount(row.tokens) + " tokens").foregroundStyle(.secondary)
                        .frame(width: 106, alignment: .trailing)
                    Text(usd(row.cost)).fontWeight(.medium).frame(minWidth: 76, alignment: .trailing)
                }.font(.callout).monospacedDigit().accessibilityElement(children: .combine)
                    .help(row.tokens.formatted() + " tokens · " + exactUSD(row.cost, detailed: true))
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle("Track Telegram usage on this Mac", isOn: tracking)
                .toggleStyle(.switch).controlSize(.small)
            Text("Checks all Telegram sessions on this gateway. Saves only daily totals and check information.")
                .foregroundStyle(.secondary)
            if tracker.enabled {
                HStack {
                    Button("Refresh today") { tracker.refresh(calendar: meter.agentCalendar, force: true) }
                        .disabled(tracker.reading)
                    if tracker.reading { ProgressView().controlSize(.small) }
                    if let checked = tracker.history.checked {
                        Text("Last check " + checked.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                }
                if tracker.notice != nil || tracker.executable != nil {
                    HStack {
                        Button("Choose command…", action: chooseCommand)
                            .help("Select an existing OpenClaw executable in a custom folder")
                        if let url = tracker.executable {
                            Text("Custom command").foregroundStyle(.secondary).help(url.path)
                            Button("Use automatic detection") { tracker.select(nil, calendar: meter.agentCalendar) }
                                .buttonStyle(.link)
                        }
                    }.alert("Choose an executable named openclaw", isPresented: $invalidCommand) {
                        Button("OK") {}
                    } message: { Text("Find the working command in Terminal with command -v openclaw.") }
                }
                if let notice = tracker.notice {
                    Label(notice, systemImage: "exclamationmark.circle").fixedSize(horizontal: false, vertical: true)
                } else if tracker.history.checkedDays < 30 {
                    Text("Checking the last 30 days in the background · \(tracker.history.checkedDays) of 30")
                        .foregroundStyle(.secondary)
                }
                if cloud.committed || sync.state != nil {
                    Toggle("Share this Mac’s OpenClaw estimates in sync", isOn: sharing)
                        .disabled(!canShare && !sharing.wrappedValue)
                    Text("Shares dates, token counts and estimated dollars. Only share from one Mac per gateway.")
                        .foregroundStyle(.secondary)
                }
            }
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }

    var body: some View {
        let rows = OpenClawDay.grouped(meter.snapshot?.openClaw ?? [], in: period)
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label("OpenClaw · Telegram", systemImage: "paperplane").font(.headline)
                Spacer()
                ExternalLink("Setup guide", destination: URL(string: "https://github.com/shimoverse/codex-cost-lens/blob/main/docs/openclaw.md")!)
                    .font(.callout)
            }
            Label("Separate estimate · May overlap with Codex", systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary)
                .help("Up to 30 days at Standard API rates for supported OpenAI models.")
            if !meter.canBrowse {
                Text("Check your Codex sign-in to see estimates.").foregroundStyle(.secondary)
            } else if !rows.isEmpty {
                if !tracker.enabled { Text("From synced Macs").font(.callout).foregroundStyle(.secondary) }
                else if canShare { Text("This Mac and synced Macs").font(.callout).foregroundStyle(.secondary) }
                breakdown(rows)
                if rows.count > 5 {
                    Button(allDays ? "Show fewer days" : "Show all " + String(rows.count) + " days") {
                        allDays.toggle()
                    }.buttonStyle(.link)
                }
            } else if tracker.enabled && tracker.history.checked != nil {
                Text("No matching Telegram usage found yet for these dates.").foregroundStyle(.secondary)
            } else if !tracker.enabled {
                Text("Start on the Mac running OpenClaw. If that’s another Mac, enable tracking and sharing there.")
                    .foregroundStyle(.secondary)
            }
            controls
            Divider()
            HStack {
                Label("Hermes", systemImage: "terminal").font(.headline)
                Spacer()
                if period.hermesRequests > 0 {
                    Text(usd(period.hermesCost) + " included in the main estimate").monospacedDigit()
                } else {
                    Text("No priced requests in this period").foregroundStyle(.secondary)
                }
            }
            HermesConnector(expanded: $hermes, inclusion: hermesSync)
        }.fixedSize(horizontal: false, vertical: true)
    }
}
