import SwiftUI
import AppKit

// No account reads or session scans. README images use generated requests.
@main struct Preview {
    @MainActor static func render<V: View>(_ view: V, _ name: String) throws {
        // ImageRenderer replaces native controls with warning graphics. Host the
        // real form offscreen to capture its text fields, links and checkboxes.
        let host = NSHostingView(rootView: view.background(Color.white).environment(\.colorScheme, .light))
        let size = NSIntegralRect(NSRect(origin: .zero, size: host.fittingSize)).size
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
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

    // Illustration using the installer artwork and icon positions from packaging/dmg.py.
    @MainActor static func installer() throws {
        guard let background = NSImage(contentsOfFile: ".build/preview-art/Install@2x.png"),
              let icon = NSImage(contentsOfFile: ".build/preview-art/CostLens.iconset/icon_128x128@2x.png")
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
            item(icon, name: "Cost Lens").position(x: 161, y: 197)
            item(applications, name: "Applications").position(x: 459, y: 197)
        }.frame(width: 620, height: 350), "install")
    }

    @MainActor static func setupScreens() throws {
        // Exercise the real views without starting a scanner, advertising a service
        // or opening the installed app's pairing store.
        let meter = Meter(start: false)
        meter.online = true
        try render(Setup(meter: meter, join: {}, close: {}), "setup")
        let sync = LocalSync(discovery: false, load: false)
        let now = Date()
        sync.update(scope: "example", snapshot: Snapshot(date: now), plan: nil)
        try render(SyncView(meter: meter, sync: sync, close: {}), "sync")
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
        try render(view, "linked")
        try render(view.showingHermes(), "hermes")
    }

    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try installer()
        try setupScreens()
        let meter = Meter(start: false)
        let calendar = Calendar.billing
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 7, hour: 14, minute: 20))!
        let events = (0...102).map { j -> Event in
            let input = j < 21 ? [135000,180000,180000,234000][j % 4] : 180000
            let counts = Counts(input_tokens: input, cached_input_tokens: 72500, cache_write_input_tokens: 0,
                                output_tokens: 600, total_tokens: input + 600)
            return Event(date: calendar.date(byAdding: .day, value: -j, to: now)!, model: "gpt-6.3-astra",
                  counts: counts, cumulative: j*180600, owner: "example",
                  effort: [.medium, .high, .high, .xhigh][j % 4],
                  reasoningTokens: [125, 275, 300, 460][j % 4])
        }
        meter.snapshot = Snapshot(events: events, files: 1, date: now)
        meter.rebuild()
        meter.plan = Plan(day: 18, price: 20)
        meter.online = true
        meter.account = AccountStatus(checked: now, weekly: WeeklyUsage(used: 35, recorded: now, resets: now.addingTimeInterval(259200)),
                                      available: 2, nextExpiry: now.addingTimeInterval(864000), scope: nil, syncID: "example")
        let buckets = (0...18).map { offset -> [String: Any] in
            let date = calendar.date(byAdding: .day, value: -offset-2, to: now)!
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let label = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            let sample = [438_500, 1_840_300, 2_516_000, 90_000, 840_700, 1_259_100, 327_000, 674_000, 1_610_000]
            return ["startDate": label, "tokens": sample[offset % sample.count]]
        }
        let accountData = try JSONSerialization.data(withJSONObject: ["dailyUsageBuckets": buckets])
        meter.activity = try AccountActivity(accountData, scope: "example")
        meter.resetDates = [now]
        meter.rebuild()
        try render(Panel(meter:meter, showSetup:{}), "panel")
        try render(Panel(meter:meter, showSetup:{}, showingActivity: true), "activity")
        try render(Panel(meter:meter, showSetup:{}, details: true), "pricing")
        try render(Panel(meter:meter, showSetup:{}, details: true, byEffort: true), "effort")
        let quota = meter.quota(at: now)
        let label = MenuQuotaLabel(quota: quota).font(.system(size: 13)).padding(.horizontal, 12).frame(height: 30)
        try render(HStack(spacing: 0) {
            label.foregroundStyle(.black).background(Color(white: 0.94))
            label.foregroundStyle(.white).background(Color(white: 0.15)).environment(\.colorScheme, .dark)
        }, "menu-bar")

        // An account update from another device must never become local spending.
        let estimate = meter.periods[0].total
        precondition(estimate > 0 && quota.title == "65%")
        meter.account = AccountStatus(checked: now, weekly: WeeklyUsage(used: 50, recorded: now,
            resets: now.addingTimeInterval(259200)), available: nil, nextExpiry: nil, scope: nil)
        meter.rebuild()
        precondition(meter.quota(at: now).title == "50%" && meter.periods[0].total == estimate)
        meter.snapshot = Snapshot(date: now)
        meter.rebuild()
        precondition(meter.quota(at: now).title == "50%" && !meter.periods[0].available)
        print("PASS • sample screens and independent account balance and local estimates")
    }
}
