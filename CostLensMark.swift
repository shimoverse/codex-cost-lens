import AppKit

// Same silhouette in the app icon, installer and menu bar. The small mark
// leaves more space around the needle so the gap survives at 1×.
struct CostLensMark {
    static let menuSize = NSSize(width: 18, height: 18)
    static let angle = CGFloat.pi / 12

    let ring: CGPath
    let needle: CGPath

    init(compact: Bool) {
        let arc = CGMutablePath()
        arc.addArc(center: .zero, radius: compact ? 6.5 : 237, startAngle: 62 * .pi / 180,
                   endAngle: 328 * .pi / 180, clockwise: false)
        ring = arc.copy(strokingWithWidth: compact ? 2.75 : 136, lineCap: .round, lineJoin: .round, miterLimit: 1)

        let pointer = CGMutablePath()
        pointer.addArc(center: .zero, radius: compact ? 2.1 : 80, startAngle: 74 * .pi / 180,
                       endAngle: 286 * .pi / 180, clockwise: false)
        let tip: CGFloat = compact ? 7.7 : 292
        let radius: CGFloat = compact ? 0.4 : 12
        pointer.addLine(to: CGPoint(x: tip, y: -radius))
        pointer.addCurve(to: CGPoint(x: tip, y: radius),
                         control1: CGPoint(x: tip + 1.2 * radius, y: -0.67 * radius),
                         control2: CGPoint(x: tip + 1.2 * radius, y: 0.67 * radius))
        pointer.closeSubpath()
        needle = pointer
    }

    static func drawSymbol(in context: CGContext, ink: NSColor, gradient: NSGradient? = nil) {
        let mark = CostLensMark(compact: true)
        context.saveGState()
        context.translateBy(x: menuSize.width / 2, y: menuSize.height / 2)
        context.setFillColor(ink.cgColor)
        context.addPath(mark.ring)
        if let gradient {
            context.saveGState()
            context.clip()
            gradient.draw(from: CGPoint(x: 0, y: -8), to: CGPoint(x: 0, y: 8), options: [])
            context.restoreGState()
        } else {
            context.fillPath()
        }
        context.rotate(by: angle)
        context.addPath(mark.needle)
        context.fillPath()
        context.restoreGState()
    }

    private static func symbol(ink: NSColor, gradient: NSGradient? = nil) -> NSImage {
        let image = NSImage(size: menuSize, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            drawSymbol(in: context, ink: ink, gradient: gradient)
            return true
        }
        image.isTemplate = gradient == nil
        return image
    }

    static let menuIcon = symbol(ink: .black)

    // Darken Aurora on white so the top of the ring stays legible.
    static let lightTitle = symbol(ink: color(0x10346B),
                                   gradient: NSGradient(colors: [0x5636DD, 0x0960D8, 0x008683].map(color)))
    static let darkTitle = symbol(ink: color(0xE9F8FF),
                                  gradient: NSGradient(colors: [0x9881FF, 0x52AAFF, 0x3BFFDA].map(color)))

    static func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}
