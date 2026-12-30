import AppKit
import SwiftUI

struct UpdateSettings: View {
    @ObservedObject private var updates = AppUpdates.shared
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            BackButton(action: back)
            HStack {
                CostLensTitle()
                Spacer()
                Text("Installed v" + AppUpdates.version).foregroundStyle(.secondary)
            }
            Toggle("Automatic updates", isOn: $updates.automatic)
                .toggleStyle(.switch).controlSize(.small).disabled(!updates.supported)
            Text(updates.automatic
                 ? "Checks GitHub daily and installs signed releases when the menu and dashboard are closed."
                 : "Check GitHub manually to see if a newer release is available.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !updates.status.isEmpty {
                Text(updates.status).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Check for Updates") { updates.checkNow() }.disabled(updates.busy || !updates.supported)
                Spacer()
                ExternalLink("Releases", destination: ReleaseSource.releasesURL.appending(path: "latest"))
            }
        }.padding(18)
        .onAppear { updates.refreshWhenOpened() }
    }
}

@MainActor final class DashboardWindow: NSWindow, NSWindowDelegate {
    var closed: (() -> Void)?
    private let meter: Meter

    init(meter: Meter, selection: MenuPeriod) {
        self.meter = meter
        super.init(contentRect: NSRect(x: 0, y: 0, width: 980, height: 650),
                   styleMask: [.titled, .closable, .resizable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = "ChatGPT Cost Lens — Dashboard"
        isReleasedWhenClosed = false
        isRestorable = false
        contentMinSize = NSSize(width: 800, height: 490)
        delegate = self
        let host = NSHostingView(rootView: Dashboard(meter: meter, selection: selection))
        host.sizingOptions = []
        contentView = host
        center()
        setFrameAutosaveName("ProjectsDashboard")
    }

    func show() {
        if isMiniaturized { deminiaturize(nil) }
        else { meter.scanOnOpen() }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    func windowDidDeminiaturize(_ notification: Notification) { meter.scanOnOpen() }
    func windowWillClose(_ notification: Notification) { closed?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers {
            if key == "w" { performClose(nil); return true }
            if key == "m" { performMiniaturize(nil); return true }
            if firstResponder is NSTextView,
               let action = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)),
                             "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:))][key] {
                return NSApp.sendAction(action, to: firstResponder, from: self)
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

extension Meter {
    var dashboardNow: Date {
        #if RENDER
        snapshot?.date ?? Date()
        #else
        Date()
        #endif
    }

    var canBrowse: Bool {
        guard online else { return true }
        return account?.syncID != nil && account?.fresh(dashboardNow) == true
    }
}

struct Dashboard: View {
    @ObservedObject var meter: Meter
    let selection: MenuPeriod
    private let destinations = Destinations()

    var body: some View {
        Group {
            if meter.periods.count == 7 {
                ProjectDetails(meter: meter, destinations: destinations, selection: selection, page: $meter.dashboardPage)
                    .id(meter.account?.syncID)
                    .id(meter.cloud.signedIn)
                    .id(meter.online)
            } else {
                ProgressView("Reading local usage…")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private func count(_ n: Int, _ unit: String) -> String {
    compactCount(n) + " " + unit + (n == 1 ? "" : "s")
}

enum DashboardPage: Equatable {
    case daily, resets, chats, tool(DashboardTool)
}

#if FIREBASE_ANALYTICS
struct DashboardPrivacy: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Privacy on this Mac").font(.headline)
            AnalyticsConsent()
            Text("You can sync Macs without sharing analytics.").font(.callout)
        }.frame(width: 320, alignment: .leading).padding(18)
    }
}
#endif

struct ProjectDetails: View {
    @ObservedObject var meter: Meter
    let destinations: Destinations
    @State var selection: MenuPeriod?
    @Binding var page: DashboardPage
    @State var dailyMetric: DailyMetric = .cost
    @StateObject var comparison = ComparisonSession()
    @State var byEffort = false
    @State var projectID: String?
    @State var query = ""
    @State var recent = false
    @State private var failed = false
    #if FIREBASE_ANALYTICS
    @State private var showingPrivacy = false
    #endif
    @FocusState private var searching: Bool

    private var period: Period {
        let selected = selection.map { meter.periods[MenuPeriod.selection($0, plan: meter.plan).rawValue] } ?? archive
        // Withhold a previous account's numbers even if a check expires
        // before the filtered snapshot arrives. Manual comparisons still work.
        guard meter.canBrowse else { return Period(from: selected.from, to: selected.to, calendar: selected.calendar) }
        return selected
    }
    private var archive: Period { meter.periods[6] }
    private var work: WorkBreakdown { period.work }
    private var project: WorkProject? { work.projects.first { $0.id == projectID } }
    private var checking: Bool { meter.online && meter.checking }
    private var filter: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func price(_ amount: Double) -> some View {
        Text(usd(amount)).monospacedDigit().lineLimit(1).fixedSize()
            .help(exactUSD(amount, detailed: true))
    }

    private func sidebarIcon(_ symbol: String, selected: Bool) -> some View {
        Image(systemName: symbol)
            .symbolVariant(selected ? .fill : .none)
            .frame(width: 20)
            .foregroundStyle(selected ? accent : .secondary)
            .accessibilityHidden(true)
    }

    private func sidebarRow(_ item: WorkProject?) -> some View {
        let selected = page == .chats && project?.id == item?.id
        let title = item?.name ?? "All chats"
        let total = item?.total ?? work.total
        let detail = count(item?.chats.count ?? work.chats.count, "chat") + (item == nil ? " · This Mac" : "")
        return Button {
            page = .chats
            projectID = item?.id
            query = ""
            searching = false
        } label: {
            HStack(spacing: 10) {
                sidebarIcon(item == nil ? LensSymbol.messages : "folder", selected: selected)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                price(total).font(.callout.weight(.medium))
            }.padding(.horizontal, 10).frame(height: item == nil ? 50 : 46)
                .background(selected ? accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title)
            .accessibilityLabel(title + ", " + detail + ", " + usd(total))
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func link(_ destination: DashboardPage, _ title: String, _ symbol: String) -> some View {
        let selected = page == destination
        return Button {
            searching = false
            page = destination
        } label: {
            HStack(spacing: 10) {
                sidebarIcon(symbol, selected: selected)
                Text(title).fontWeight(selected ? .semibold : .medium)
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).frame(height: 33)
                .background(selected ? accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 7) {
            sidebarRow(nil)
            HStack {
                Text("Projects")
                Spacer()
                Text(compactCount(work.projects.count))
            }.font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(work.projects) { sidebarRow($0) }
                    }
                }.scrollBounceBehavior(.basedOnSize)
                    .onChange(of: selection) {
                        if page == .chats, let project { proxy.scrollTo(project.id) }
                        else if let first = work.projects.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
            }
            if selection != nil && archive.work.chats.count > work.chats.count {
                let archiveSummary = count(archive.work.projects.count, "project") + " · " + count(archive.work.chats.count, "chat")
                Button {
                    selection = nil
                    page = .chats
                    query = ""
                    projectID = nil
                } label: {
                    Label("Show all available", systemImage: "clock.arrow.circlepath")
                        .fontWeight(.medium).foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.horizontal, 10)
                    .help(archiveSummary).accessibilityValue(archiveSummary)
            }
        }
    }

    private var tools: [DashboardTool] {
        DashboardTool.allCases.filter { meter.online || $0 != .activity }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            CostLensTitle().padding(.horizontal, 10).padding(.bottom, 4)
            link(.daily, "Daily costs", "chart.bar")
            if let history = meter.visibleResetHistory(at: meter.dashboardNow) {
                Button {
                    searching = false
                    page = .resets
                } label: {
                    HStack(spacing: 10) {
                        sidebarIcon(LensSymbol.resetHistory, selected: page == .resets)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Reset history").fontWeight(page == .resets ? .semibold : .medium)
                            if let last = history.last {
                                Text(last.summary).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).minimumScaleFactor(0.85)
                            }
                        }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 10).frame(height: 44)
                        .background(page == .resets ? accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(history.last?.help ?? "Reset history")
                    .accessibilityLabel("Reset history").accessibilityValue(history.last?.accessibility ?? "")
                    .accessibilityAddTraits(page == .resets ? [.isSelected] : [])
            }
            if meter.canBrowse {
                projects.opacity(checking ? 0 : 1).accessibilityHidden(checking).disabled(checking)
                    .overlay { if checking { ProgressView("Checking account…").controlSize(.small) } }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if checking { ProgressView("Checking account…") }
                    else {
                        Text("Verify your Codex account to see projects and chats.").foregroundStyle(.secondary)
                        Button("Try again") { meter.reload() }
                    }
                }.padding(10).frame(maxHeight: .infinity, alignment: .top)
            }
            Divider()
            VStack(spacing: 1) {
                ForEach(tools) { tool in link(.tool(tool), tool.title, tool.symbol) }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("v" + AppUpdates.version)
                    #if FIREBASE_ANALYTICS
                    Button { showingPrivacy.toggle() } label: {
                        Image(systemName: "lock.shield").font(.system(size: 15, weight: .medium))
                            .frame(width: 28, height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Privacy on this Mac").accessibilityLabel("Privacy on this Mac")
                        .popover(isPresented: $showingPrivacy, arrowEdge: .leading) {
                            DashboardPrivacy().foregroundStyle(.primary)
                        }
                    #endif
                }
                Spacer()
                Button { meter.reload() } label: {
                    Label(meter.loading ? "Scanning…" : "Refresh", systemImage: "arrow.clockwise")
                }.buttonStyle(.plain).disabled(meter.loading || meter.checking || meter.checkingActivity)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 10)
        }.padding(.horizontal, 12).padding(.vertical, 16).frame(width: 255)
            .background(Color(nsColor: .windowBackgroundColor))
    }

    private var rangePicker: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Picker("Dates", selection: $selection) {
                ForEach(MenuPeriod.choices(plan: meter.plan), id: \.self) { item in
                    Text(item.label).tag(Optional(item))
                }
                if meter.plan != nil {
                    ForEach(MenuPeriod.past, id: \.self) { item in
                        Text(range(meter.periods[item.rawValue])).tag(Optional(item))
                    }
                }
                Divider()
                Text("All available").tag(nil as MenuPeriod?)
            }.labelsHidden().fixedSize().accessibilityLabel("Dates")
            Text(range(period)).font(.callout).foregroundStyle(.secondary)
                .help(selection == nil ? "Up to 135 days of recorded usage" : range(period))
        }
    }

    private var header: some View {
        let title = project?.name ?? "All chats"
        let chats = project?.chats.count ?? work.chats.count
        let requests = project?.requests ?? work.requests
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(title).font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle).help(title)
                        if let path = project?.folderPath, destinations.canOpenFolder(path) {
                            Button {
                                guard meter.canBrowse, !meter.checking, project?.folderPath == path else { return }
                                destinations.openFolder(path) { failed = !$0 }
                            } label: { Label("Open folder", systemImage: "folder") }
                                .controlSize(.small).fixedSize().help("Open folder in Finder")
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        price(project?.total ?? work.total).font(.system(size: 25, weight: .semibold))
                        Text("at API rates").foregroundStyle(.secondary)
                    }
                    Text(count(chats, "chat") + " · " + count(requests, "request") + " · This Mac")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                rangePicker
            }
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(project == nil ? "Find a chat, project or date" : "Find a chat or date", text: $query)
                        .textFieldStyle(.plain).autocorrectionDisabled().focused($searching)
                    if !query.isEmpty {
                        Button { query = ""; searching = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }.padding(.horizontal, 9).frame(height: 30)
                    .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                    .overlay { if searching { RoundedRectangle(cornerRadius: 7).strokeBorder(accent, lineWidth: 2) } }
                Picker("Sort", selection: $recent) {
                    Text("Highest cost").tag(false)
                    Text("Most recent").tag(true)
                }.labelsHidden().fixedSize().accessibilityLabel("Sort chats")
            }
        }.padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
    }

    @ViewBuilder private func chatRow(_ chat: WorkChat) -> some View {
        let opens = destinations.canOpenChat(chat.threadID)
        let source = opens ? "Open in " + destinations.appName : "No link"
        let agents = chat.agentCount == 0 ? "" : " · " + count(chat.agentCount, "agent")
        let details = (project == nil ? chat.projectName + " · " : "") + chat.dateLabel + " · " + count(chat.requests, "request") + agents
        let row = HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(chat.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.tail)
                Text(details).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if opens {
                Image(systemName: LensSymbol.externalLink).foregroundStyle(accent)
                    .accessibilityHidden(true)
            } else {
                Text(source).font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            price(chat.total).fontWeight(.medium).frame(minWidth: 72, alignment: .trailing)
        }.padding(.vertical, 11).contentShape(Rectangle())
        let help = chat.name + " · " + source + (chat.agentCount > 0 ? "\nIncludes requests from linked agents." : "")
        if opens {
            Button {
                guard meter.canBrowse, !meter.checking,
                      work.chats.contains(where: { $0.id == chat.id && $0.threadID == chat.threadID }) else { return }
                destinations.openChat(chat.threadID) { failed = !$0 }
            } label: { row }.buttonStyle(.plain).help(help)
                .accessibilityLabel([chat.name, details, usd(chat.total), source].joined(separator: ", "))
        } else {
            row.accessibilityElement(children: .combine).help(help)
        }
    }

    private var rows: some View {
        let input = project?.chats ?? work.chats
        let term = filter
        var result = term.isEmpty ? input : input.filter {
            $0.name.localizedCaseInsensitiveContains(term) || $0.dateLabel.localizedCaseInsensitiveContains(term) ||
                (project == nil && $0.projectName.localizedCaseInsensitiveContains(term))
        }
        if recent { result.sort { $0.last == $1.last ? $0.id < $1.id : $0.last > $1.last } }
        return VStack(spacing: 0) {
            if !term.isEmpty {
                HStack {
                    Text(result.count == 1 ? "1 match" : compactCount(result.count) + " matches")
                    Spacer()
                    price(result.reduce(0) { $0 + $1.total })
                }.font(.callout).foregroundStyle(.secondary).padding(.bottom, 8)
            }
            Divider()
            if result.isEmpty {
                VStack(spacing: 10) {
                    Text(term.isEmpty ? "No local chat costs for these dates" : "No matching chats").font(.headline)
                    if !term.isEmpty {
                        Button("Clear search") { query = "" }
                    } else if selection != nil && !archive.work.chats.isEmpty {
                        Button("Show all available") { selection = nil }
                    } else {
                        Text("Chat details appear when this Mac records priced Codex requests.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(result) { chat in
                            chatRow(chat)
                            Divider()
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize)
                    .id(projectID).id(selection).id(recent).id(term)
            }
        }.padding(.horizontal, 24)
    }

    private func other(_ name: String, _ description: String, cost: Double, estimated: Bool = false) -> some View {
        HStack {
            Text(name).fontWeight(.medium)
            Text(description).foregroundStyle(.secondary)
            Spacer()
            Text(estimateUSD(cost, modeled: estimated)).monospacedDigit().help(exactUSD(cost, detailed: true))
        }.font(.callout).accessibilityElement(children: .combine)
    }

    @ViewBuilder private var sources: some View {
        if project == nil && (period.requests > work.requests || period.history != nil) {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 7) {
                    if period.hermesRequests > 0 {
                        other("Hermes", "Request totals only", cost: period.hermesCost)
                    }
                    if period.unmatchedRequests > 0 {
                        let synced = meter.hasSyncedUsage()
                        other(synced ? "Synced usage" : "Other requests", "No matching chat on this Mac", cost: period.unmatchedCost)
                    }
                    if let history = period.history {
                        other("Account history", "Estimated from daily totals", cost: history.cost, estimated: true)
                    }
                }.padding(.top, 5)
            } label: {
                HStack {
                    Text("Including other activity").fontWeight(.semibold)
                    Spacer()
                    Text(period.estimateLabel).fontWeight(.semibold).monospacedDigit().help(period.estimateDescription)
                }
            }.disclosureGroupStyle(DashboardDisclosureStyle())
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 24).padding(.vertical, 16)
        }
    }

    private func heading(_ title: String) -> some View {
        HStack(alignment: .top) {
            Text(title).font(.title2.weight(.semibold))
            Spacer()
            rangePicker
        }.padding(.horizontal, 24).padding(.top, 22)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .daily:
            heading("Daily costs")
            DailyCostsView(period: period, metric: $dailyMetric) { selection = .rolling }
                .id(ComparisonScope(period: period, account: meter.account?.syncID))
        case .resets:
            ResetHistoryView(meter: meter)
        case .tool(let tool):
            heading(tool.title)
            DashboardTools(meter: meter, period: period, tool: tool, selection: selection,
                           comparison: comparison, byEffort: $byEffort)
                .id(tool)
        case .chats:
            if meter.canBrowse {
                VStack(spacing: 0) {
                    header
                    rows.frame(maxWidth: .infinity, maxHeight: .infinity)
                    sources
                }.opacity(checking ? 0 : 1).accessibilityHidden(checking).disabled(checking)
                    .overlay { if checking { ProgressView("Checking account…") } }
            } else {
                ContentUnavailableView("Check your Codex account", systemImage: "person.crop.circle")
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
        }
        .onChange(of: meter.dashboardPeriod) {
            // A new choice in the menu carries into an existing window.
            // Bringing the window back alone keeps its own dates and drafts.
            if let requested = meter.dashboardPeriod { selection = requested }
        }
        .onChange(of: selection) {
            if project == nil { projectID = nil }
        }
        .onChange(of: ComparisonScope(period: period, account: meter.account?.syncID)) { comparison.reset() }
        .onChange(of: meter.plan) {
            if meter.plan == nil && selection?.isCycle == true { selection = .rolling }
        }
        .onExitCommand {
            guard page == .chats else { return }
            if !query.isEmpty { query = "" }
            else if projectID != nil { projectID = nil }
        }
        .alert("Couldn’t open this item", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: { Text("Check that the app or folder is still available on this Mac.") }
    }
}
