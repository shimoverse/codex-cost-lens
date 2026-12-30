import SwiftUI
import AppKit

// No account reads or session scans. README images use generated requests.
@main struct Preview {
    @MainActor static func render<V: View>(_ view: V, _ name: String, dark: Bool = false) throws {
        // ImageRenderer replaces native controls with warning graphics. Host the
        // real form offscreen to capture its text fields, links and checkboxes.
        let background = dark ? Color(white: 0.12) : Color.white
        let host = NSHostingView(rootView: view.background(background).environment(\.colorScheme, dark ? .dark : .light))
        let size = NSIntegralRect(NSRect(origin: .zero, size: host.fittingSize)).size
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw CocoaError(.fileWriteUnknown)
        }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        // Publish the rendered pixels without any optional EXIF or text fields.
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try writePNG(png, name)
    }

    static func writePNG(_ png: Data, _ name: String) throws {
        var output = Data(png.prefix(8))
        var offset = 8
        while offset + 12 <= png.count {
            let length = png[offset..<(offset + 4)].reduce(0) { $0 * 256 + Int($1) }
            let end = offset + 12 + length
            guard end <= png.count else { throw CocoaError(.fileReadCorruptFile) }
            let type = String(decoding: png[(offset + 4)..<(offset + 8)], as: UTF8.self)
            if ["IHDR", "sRGB", "PLTE", "tRNS", "IDAT", "IEND"].contains(type) {
                output.append(png[offset..<end])
            }
            offset = end
        }
        try output.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }

    @MainActor static func menuBar(_ sample: QuotaDisplay, now: Date) throws {
        precondition(CostLensMark.menuIcon.isTemplate && CostLensMark.menuIcon.size == NSSize(width: 18, height: 18))
        precondition(!CostLensMark.lightTitle.isTemplate && !CostLensMark.darkTitle.isTemplate)
        for symbol in ["clock.badge.questionmark", "calendar.badge.checkmark", LensSymbol.messages, LensSymbol.resetHistory, LensSymbol.pairingCode,
                       LensSymbol.cloudSync, LensSymbol.externalLink] {
            precondition(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, symbol)
        }

        func label(_ quota: QuotaDisplay) -> some View {
            let item = MenuQuotaLabel(quota: quota).font(.system(size: 13)).padding(.horizontal, 12).frame(height: 30)
            return HStack(spacing: 0) {
                item.foregroundStyle(.black).background(Color(white: 0.94))
                item.foregroundStyle(.white).background(Color(white: 0.15)).environment(\.colorScheme, .dark)
            }
        }
        try render(label(sample), "menu-bar")

        // Distinguish a real zero from an unavailable or pending reading.
        func reading(_ used: Double) -> QuotaDisplay {
            let weekly = WeeklyUsage(used: used, recorded: now, resets: now.addingTimeInterval(3600))
            let report = AccountStatus(checked: now, weekly: weekly, available: nil, nextExpiry: nil, scope: nil)
            return QuotaDisplay(online: true, checking: false, report: report, now: now)
        }
        try render(VStack(spacing: 2) {
            label(reading(0))
            label(reading(0.01))
            label(reading(100))
            label(QuotaDisplay(online: true, checking: true, report: nil, now: now))
            label(QuotaDisplay(online: false, checking: false, report: nil, now: now))
        }, "menu-states")
    }

    // Illustration using the installer artwork and icon positions from packaging/dmg.py.
    @MainActor static func installer() throws {
        let iconFile = URL(fileURLWithPath: ".build/preview-art/CostLens.iconset/icon_128x128@2x.png")
        try writePNG(Data(contentsOf: iconFile), "app-icon")
        guard let background = NSImage(contentsOfFile: ".build/preview-art/Install@2x.png"),
              let icon = NSImage(contentsOf: iconFile)
        else { throw CocoaError(.fileReadCorruptFile) }
        let applications = NSWorkspace.shared.icon(forFile: "/Applications")
        func item(_ image: NSImage, name: String) -> some View {
            VStack(spacing: 5) {
                Image(nsImage: image).resizable().frame(width: 108, height: 108)
                Text(name).font(.system(size: 14, weight: .medium))
            }
        }
        try render(ZStack {
            Image(nsImage: background).resizable()
            item(icon, name: "ChatGPT Cost Lens").position(x: 161, y: 197)
            item(applications, name: "Applications").position(x: 459, y: 197)
        }.frame(width: 620, height: 350), "install")
    }

    @MainActor static func setupScreens() throws {
        // Exercise the real views without starting a scanner, advertising a service
        // or opening the installed app's pairing store.
        let meter = Meter(start: false)
        meter.online = true
        try render(Setup(meter: meter, close: {}), "setup")
        let sync = LocalSync(discovery: false, load: false)
        let now = Date()
        sync.update(scope: "example", snapshot: Snapshot(date: now), plan: nil)
        meter.snapshot = Snapshot(date: now)
        meter.account = AccountStatus(checked: now, weekly: nil, available: 2, nextExpiry: nil, scope: nil, syncID: "example")
        let start = SyncChoices(meter: meter, sync: sync, cloud: meter.cloud, firstRun: true, showPlan: {}, close: {})
        try render(start, "onboarding")
        try render(start, "onboarding-dark", dark: true)
        let sample = Meter(start: false)
        sample.online = true
        sample.account = meter.account
        sample.iCloud.showSample(owner: "example")
        let icloud = SyncChoices(meter: sample, sync: sync, cloud: sample.cloud, showPlan: {}, close: {})
        try render(icloud, "icloud")
        try render(icloud, "icloud-dark", dark: true)
        meter.cloud.previewAvailable = false
        try render(start, "community")
        meter.cloud.previewAvailable = true
        try render(start.showingGoogle(), "google")
        try render(start.showingCode(), "sync")
        try render(SyncView(meter: meter, sync: sync, upgrade: {}, close: {}).showingHermes(), "hermes-local")
        try render(SyncView(meter: meter, sync: sync, entering: true, close: {}), "enter-code")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SyncStore(folder: folder)
        let primary = UUID(uuidString: "AAAA0000-0000-0000-0000-000000000000")!
        let secondary = UUID(uuidString: "BBBB0000-0000-0000-0000-000000000000")!
        let batch = try SyncBatch(Snapshot(date: now.addingTimeInterval(-60)), device: primary,
                                  scope: "example", includeHermes: false)
        try store.save(SyncState(id: secondary, primary: primary, owner: "example",
                                 secrets: [primary: Data(count: 16)], sources: [batch],
                                 plan: nil, zone: "UTC", includeHermes: false))
        let linked = LocalSync(store: store, discovery: false)
        linked.update(scope: "example", snapshot: Snapshot(date: now), plan: nil)
        let view = SyncView(meter: meter, sync: linked, close: {})
        let upgrade = SyncChoices(meter: meter, sync: linked, cloud: meter.cloud, showPlan: {}, close: {})
        try render(upgrade, "linked")
        try render(upgrade.showingGoogle(), "upgrade")
        try render(view.showingHermes(), "hermes")
        meter.cloud.sample(email: "alex@example.com", committed: true)
        try render(start, "google-connected")
        try render(start, "google-dark", dark: true)
        meter.cloud.sample(committed: true)
        try render(start, "google-signed-out")
    }

    @MainActor static func resetScreens() throws {
        let meter = Meter(start: false)
        let calendar = ResetHistory.calendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 14))!
        let scheduled = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
        meter.online = true
        meter.snapshot = Snapshot(date: now)
        meter.account = AccountStatus(checked: now, weekly: WeeklyUsage(used: 24, recorded: now, resets: scheduled),
                                      available: 2, nextExpiry: nil, scope: nil, syncID: String(repeating: "a", count: 64))
        meter.plan = Plan(day: 22, price: 20)
        meter.rebuild(at: now)
        meter.loadSampleHistory(at: now, from: URL(fileURLWithPath: ".build/reset-sample"))
        let history = meter.visibleResetHistory(at: now)
        precondition(history?.nextPossible(at: now, scheduled: scheduled)?.source == .previous)
        let page = ProjectDetails(meter: meter, destinations: Destinations(), selection: .current, page: .constant(.resets))
        try render(page.frame(width: 980, height: 650), "reset-history")
        try render(page.frame(width: 980, height: 650), "reset-history-dark", dark: true)
        try render(page.frame(width: 800, height: 490), "reset-history-small")

        meter.account = AccountStatus(checked: now, weekly: meter.account?.weekly,
                                      available: 0, nextExpiry: nil, scope: nil, syncID: String(repeating: "a", count: 64))
        try render(ResetHistoryView(meter: meter, showSavedHistory: false).frame(width: 800, height: 650), "saved-resets-available")
        try render(ResetHistoryView(meter: meter, showSavedHistory: true).frame(width: 800, height: 850), "saved-resets-history")
    }

    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        #if FIREBASE_ANALYTICS
        precondition(NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil) != nil)
        try render(DashboardPrivacy(), "dashboard-privacy")
        #endif
        try resetScreens()
        try installer()
        try setupScreens()
        let meter = Meter(start: false)
        let calendar = Calendar.billing
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 14, minute: 20))!
        // Vary recorded work across the cycle so the chart has distinct busy and quiet days.
        let dailyInput = [198, 138, 211, 112, 164, 228, 186, 99, 115, 204, 136,
                          214, 162, 124, 155, 106, 198, 152, 121, 182, 102]
        var events = (0...102).map { j -> Event in
            let input = dailyInput[j % dailyInput.count] * 1_000
            let counts = Counts(input_tokens: input, cached_input_tokens: 72500, cache_write_input_tokens: 0,
                                output_tokens: 600, total_tokens: input + 600)
            return Event(date: calendar.date(byAdding: .day, value: -j, to: now)!, model: "gpt-6.3-astra",
                  counts: counts, cumulative: j*180600, owner: "example",
                  effort: [.medium, .high, .high, .xhigh][j % 4],
                  reasoningTokens: [125, 275, 300, 460][j % 4])
        }
        for i in 0..<100 {
            let day = calendar.date(byAdding: .day, value: -(i % 20 + 2), to: now)!
            let input = [24_000, 62_000, 38_000, 49_000, 21_000, 90_000, 36_000][i % 7]
            let counts = Counts(input_tokens: input, cached_input_tokens: 14500, cache_write_input_tokens: 0,
                                output_tokens: 400, total_tokens: input + 400)
            events.append(Event(date: day.addingTimeInterval(-Double(i + 1)), model: i % 4 == 0 ? "gpt-6.2-sol" : "gpt-6.3-astra",
                                counts: counts, cumulative: (i + 1) * (input + 400), owner: "example",
                                effort: .medium, reasoningTokens: 220))
        }
        let sampleChats: [(folder: String, name: String?)] = [
            ("Menu Bar", "Chart daily token costs"), ("Menu Bar", "Test Fast pricing"),
            ("Menu Bar", "Show remaining weekly allowance"), ("Menu Bar", "Trace a missing chat"),
            ("Storefront", "Simplify checkout"), ("Storefront", "Resize product photos"),
            ("Field Notes", "Review offline changes"), ("No project", "Plan a workshop"),
            ("Atlas", "Prepare a trip map")
        ]
        var labels = [Event: ChatLabel]()
        for (i, event) in events.enumerated() where i % 6 != 1 {
            let index = (40...56).contains(i) ? 8 : [0, 1, 0, 4, 2, 0, 6, 3, 5, 1, 7][i % 11]
            let sample = sampleChats[index]
            labels[event.billingKey] = ChatLabel(id: String(index), projectID: sample.folder,
                                                  projectName: sample.folder, title: sample.name,
                                                  threadID: index == 3 ? nil : UUID(uuidString: "00000000-0000-4000-8000-00000000000" + String(index)),
                                                  folderPath: sample.folder == "Menu Bar" ? "/Applications" : nil,
                                                  agentID: index == 0 && i % 3 == 0 ? String(i % 4) : nil)
        }
        events[1].hermes = true
        meter.snapshot = Snapshot(events: events, files: 1, date: now, chatLabels: labels)
        // Messages are independent of request counts. Include a prompt still
        // waiting for a reply, and dates with model activity but no local chat.
        for (offset, count) in [1, 0, 2, 1, 3, 2, 4, 1, 0, 2, 3, 1, 2, 2, 3, 0, 1, 3, 2, 2, 1].enumerated() {
            let day = calendar.date(byAdding: .day, value: -offset, to: now)!
            for i in 0..<count {
                let date = day.addingTimeInterval(-Double(i * 300 + 90))
                meter.snapshot?.messages.append(MessageEvent(date: date, kind: .prompt, owner: "example"))
                if offset != 3 || i != 0 {
                    meter.snapshot?.messages.append(MessageEvent(date: date.addingTimeInterval(45), kind: .reply, owner: "example"))
                }
            }
        }
        meter.rebuild(at: now)
        meter.plan = Plan(day: 22, price: 20)
        meter.online = true
        meter.account = AccountStatus(checked: now, weekly: WeeklyUsage(used: 35, recorded: now, resets: now.addingTimeInterval(259200)),
                                      available: 2, nextExpiry: now.addingTimeInterval(864000), scope: nil, syncID: "example")
        let buckets = (0...27).map { offset -> [String: Any] in
            let date = calendar.date(byAdding: .day, value: -offset-2, to: now)!
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let label = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            let recorded = events.filter { calendar.isDate($0.date, inSameDayAs: date) }
                .reduce(0) { $0 + $1.counts.input_tokens + $1.counts.output_tokens }
            let extra = [0, 148_000, 0, 302_000, 0, 0, 94_000, 0, 188_000]
            return ["startDate": label, "tokens": recorded + extra[offset % extra.count]]
        }
        let accountData = try JSONSerialization.data(withJSONObject: ["dailyUsageBuckets": buckets])
        meter.activity = try AccountActivity(accountData, scope: "example", checked: now)
        meter.rebuild(at: now)
        let estimated = meter.periods[0].estimateTotal
        precondition(estimated > meter.periods[0].total && meter.periods[5].history == nil)
        meter.rebuild(at: now.addingTimeInterval(301))
        precondition(meter.periods.allSatisfy { $0.history == nil })
        meter.rebuild(at: now)
        precondition(meter.periods[0].estimateTotal == estimated)
        try render(Panel(meter: meter, navigation: PanelRouter()), "panel")
        try render(Panel(meter: meter, navigation: PanelRouter()), "panel-dark", dark: true)
        let destinations = Destinations()
        func browser(_ selection: MenuPeriod? = .current, page: DashboardPage = .chats, project: String? = nil,
                     query: String = "", effort: Bool = false, chat: Bool = false, small: Bool = false,
                     metric: DailyMetric = .cost) -> some View {
            ProjectDetails(meter: meter, destinations: destinations, selection: selection, page: .constant(page),
                           dailyMetric: metric, comparison: ComparisonSession(chat: chat), byEffort: effort,
                           projectID: project, query: query)
                .frame(width: small ? 800 : 980, height: small ? 490 : 650)
        }
        let sampleCosts = [0.84, 1.75, 0.36, 1.09, 0.62]
        meter.snapshot?.openClaw = sampleCosts.enumerated().map { index, cost in
            let day = calendar.date(byAdding: .day, value: -index, to: now)!
            return OpenClawDay(date: calendar.startOfDay(for: day), tokens: Int(cost * 500_000), cost: cost)
        }
        try render(browser(page: .tool(.integrations)), "openclaw")
        try render(browser(page: .tool(.integrations), small: true), "openclaw-small", dark: true)
        try render(browser(page: .daily), "daily-costs")
        try render(browser(page: .daily), "daily-dark", dark: true)
        try render(browser(page: .daily, metric: .models), "daily-models")
        try render(browser(page: .daily, metric: .messages), "daily-messages", dark: true)
        try render(browser(page: .daily, small: true, metric: .messages), "messages-small")
        try render(browser(.today, page: .daily), "daily-today")
        try render(browser(.rolling, page: .daily, small: true), "daily-small")
        try render(browser(nil, page: .daily, small: true), "daily-archive", dark: true)
        try render(browser(), "projects")
        try render(browser(nil), "projects-expanded")
        try render(browser(project: "Menu Bar"), "project-chats")
        try render(browser(project: "Menu Bar"), "project-chats-dark", dark: true)
        try render(browser(query: "store"), "chat-search")
        try render(browser(query: "absent"), "empty-search")
        try render(browser(small: true), "projects-small")
        try render(Setup(meter: meter, close: {}), "edit-plan")
        try render(Panel(meter: meter, navigation: PanelRouter(selected: .today)), "today")
        try render(Panel(meter: meter, navigation: PanelRouter(selected: .previous)), "past")
        try render(Panel(meter: meter, navigation: PanelRouter(selected: .rolling)), "rolling-plan")
        try render(browser(.today, page: .tool(.activity)), "empty-activity")
        try render(browser(.today, page: .tool(.pricing)), "today-pricing")
        try render(browser(page: .tool(.comparison)), "comparison")
        try render(browser(page: .tool(.comparison), chat: true), "chat-text")
        try render(browser(page: .tool(.activity)), "activity")
        try render(browser(page: .tool(.pricing)), "pricing")
        try render(browser(page: .tool(.pricing), effort: true), "effort")
        let fullSnapshot = meter.snapshot
        for name in prices.keys.sorted().prefix(6) {
            meter.snapshot?.events.append(Event(date: now, model: name, counts: events[0].counts,
                                                cumulative: 198600, owner: "example"))
        }
        meter.rebuild(at: now)
        try render(browser(page: .daily, small: true, metric: .models), "many-models", dark: true)
        try render(browser(page: .tool(.pricing), small: true), "pricing-small", dark: true)
        meter.snapshot = Snapshot(date: now, messages: fullSnapshot?.messages ?? [])
        meter.rebuild(at: now)
        try render(browser(page: .daily, small: true), "messages-only")
        meter.snapshot = fullSnapshot
        meter.rebuild(at: now)
        let cutoff = meter.periods[0].from
        meter.snapshot?.events.removeAll { $0.date < cutoff }
        meter.rebuild(at: now)
        precondition(meter.periods[1].history != nil && !meter.periods[1].available)
        try render(browser(.previous, page: .tool(.pricing)), "history-only")
        try render(browser(.previous, page: .daily), "daily-history")
        try render(browser(.previous), "projects-history")
        meter.snapshot = fullSnapshot
        meter.rebuild(at: now)
        let quota = meter.quota(at: now)
        try menuBar(quota, now: now)

        precondition(meter.visibleActivity(at: now) != nil)
        precondition(meter.visibleActivity(at: now.addingTimeInterval(300)) == nil)
        let plan = meter.plan
        meter.plan = nil
        meter.rebuild(at: now)
        try render(Panel(meter: meter, navigation: PanelRouter()), "rolling")
        meter.plan = plan
        meter.rebuild(at: now)
        meter.account = AccountStatus(checked: now, weekly: WeeklyUsage(used: 100, recorded: now,
            resets: now.addingTimeInterval(3600)), available: 0, nextExpiry: nil, scope: nil, syncID: "example")
        precondition(meter.quota(at: now).title == "0%")
        try render(Panel(meter: meter, navigation: PanelRouter()), "exhausted")
        // An account update from another device must never become local spending.
        let estimate = meter.periods[0].total
        precondition(estimate > 0 && quota.title == "65%")
        meter.account = AccountStatus(checked: now, weekly: WeeklyUsage(used: 50, recorded: now,
            resets: now.addingTimeInterval(259200)), available: nil, nextExpiry: nil, scope: nil, syncID: "another")
        meter.rebuild(at: now)
        precondition(meter.visibleActivity(at: now) == nil)
        precondition(meter.quota(at: now).title == "50%" && meter.periods[0].estimateTotal == estimate)
        meter.snapshot = Snapshot(date: now)
        meter.rebuild(at: now)
        precondition(meter.quota(at: now).title == "50%" && !meter.periods[0].available)
        try render(Panel(meter: meter, navigation: PanelRouter()), "no-estimate")
        try render(browser(), "projects-empty")
        try render(browser(page: .daily), "daily-empty")
        meter.account = nil
        meter.readFailed = true
        try render(Panel(meter: meter, navigation: PanelRouter()), "unavailable")
        meter.online = false
        meter.rebuild(at: now)
        precondition(meter.periods.allSatisfy { $0.history == nil })
        meter.snapshot?.weekly = WeeklyUsage(used: 70, recorded: now, resets: now.addingTimeInterval(3600))
        try render(Panel(meter: meter, navigation: PanelRouter()), "offline")
        print("PASS • sample screens and independent account balance and local estimates")
    }
}
