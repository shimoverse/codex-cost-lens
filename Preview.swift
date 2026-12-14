import SwiftUI
import AppKit

// No account reads or session scans. README images use generated requests.
@main struct Preview {
    @MainActor static func render<V: View>(_ view: V, _ name: String) throws {
        let renderer = ImageRenderer(content: view.background(Color.white).environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        let bitmap = NSBitmapImageRep(cgImage: image)
        // Publish the rendered pixels without any optional EXIF or text fields.
        let png = bitmap.representation(using: .png, properties: [:])!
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

    @MainActor static func main() throws {
        let meter = Meter(start: false)
        let calendar = Calendar.billing
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 7, hour: 14, minute: 20))!
        let counts = Counts(input_tokens: 180000, cached_input_tokens: 72500, cache_write_input_tokens: 0,
                            output_tokens: 600, total_tokens: 180600)
        let events = (0...102).map { j in
            Event(date: calendar.date(byAdding: .day, value: -j, to: now)!, model: "gpt-6.3-astra", counts: counts, cumulative: j*180600)
        }
        meter.snapshot = Snapshot(events: events, files: 1, date: now)
        meter.rebuild()
        meter.plan = Plan(day: 18, price: 20)
        meter.online = true
        meter.account = AccountStatus(checked: now, weekly: WeeklyUsage(used: 35, recorded: now, resets: now.addingTimeInterval(259200)),
                                      available: 2, nextExpiry: now.addingTimeInterval(864000), scope: nil)
        meter.resetDates = [now]
        meter.rebuild()
        try render(Panel(meter:meter, showSetup:{}), "panel")
        let quota = meter.quota(at: now)
        let label = MenuQuotaLabel(quota: quota).font(.system(size: 13)).padding(.horizontal, 12).frame(height: 30)
        try render(HStack(spacing: 0) {
            label.foregroundStyle(.black).background(Color(white: 0.94))
            label.foregroundStyle(.white).background(Color(white: 0.15)).environment(\.colorScheme, .dark)
        }, "menu-bar")
    }
}
