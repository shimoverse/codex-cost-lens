// Native resources for the app bundle and the Finder disk image.
import AppKit

private let color = CostLensMark.color

func draw(_ size: NSSize, scale: CGFloat, at file: URL, _ render: () -> Void) throws {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:Int(size.width * scale),
              pixelsHigh:Int(size.height * scale), bitsPerSample:8, samplesPerPixel:4, hasAlpha:true,
              isPlanar:false, colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0),
          let context = NSGraphicsContext(bitmapImageRep:bitmap) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: scale, y: scale)
    render()
    NSGraphicsContext.restoreGraphicsState()
    guard let data = bitmap.representation(using:.png, properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to:file)
}

// Orbit in Aurora. Draw each resolution directly to keep the bevels and shadows proportional.
func icon() {
    let context = NSGraphicsContext.current!.cgContext
    let center = CGPoint(x: 512, y: 512)
    let scale = context.ctm.a
    let white = NSColor.white
    func glow(_ point: CGPoint, _ radius: CGFloat, _ tint: NSColor, opacity: CGFloat) {
        let gradient = NSGradient(starting: tint.withAlphaComponent(opacity), ending: tint.withAlphaComponent(0))!
        gradient.draw(fromCenter: point, radius: 0, toCenter: point, radius: radius, options: [])
    }
    func shadow(_ path: CGPath, _ radius: CGFloat, drop: CGFloat, ink: NSColor, alpha: CGFloat) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -drop * scale), blur: radius * scale,
                          color: ink.withAlphaComponent(alpha).cgColor)
        context.addPath(path)
        context.setFillColor(ink.cgColor)
        context.fillPath()
        context.restoreGState()
    }

    let tile = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 190, yRadius: 190)
    shadow(tile.cgPath, 24, drop: 14, ink: color(0x050B15), alpha: 0.33)
    context.saveGState()
    tile.addClip()
    NSGradient(colors: [color(0x293A62), color(0x0D1733), color(0x060C21)])!.draw(in: tile, angle: 290)
    glow(CGPoint(x: 744, y: 906), 630, color(0x1E9AB0), opacity: 0.33)
    glow(CGPoint(x: 350, y: 148), 426, color(0x3957FF), opacity: 0.24)
    context.addPath(tile.cgPath)
    context.setLineWidth(10)
    context.replacePathWithStrokedPath()
    context.clip()
    NSGradient(starting: white.withAlphaComponent(0.08), ending: white.withAlphaComponent(0.36))!
        .draw(from: CGPoint(x: 512, y: 105), to: CGPoint(x: 512, y: 922),
              options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
    context.restoreGState()

    let mark = CostLensMark(compact: false)
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    shadow(mark.ring, 26, drop: 18, ink: color(0x000113), alpha: 0.8)
    context.saveGState()
    context.addPath(mark.ring)
    context.clip()
    NSGradient(colors: [color(0x6B53FF), color(0x226FFF), color(0x00B6FF), color(0x44FFCE)])!
        .draw(from: CGPoint(x: 43, y: -308), to: CGPoint(x: -32, y: 309),
              options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
    glow(CGPoint(x: 111, y: 265), 243, color(0xC5FFFC), opacity: 0.81)
    glow(CGPoint(x: 203, y: -67), 208, color(0x5EC2FF), opacity: 0.89)
    let gloss = [white.withAlphaComponent(0.53), white.withAlphaComponent(0.07),
                 NSColor.black.withAlphaComponent(0.17), white.withAlphaComponent(0.30)]
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: gloss.map(\.cgColor) as CFArray, locations: [0, 0.32, 0.85, 1])!
    context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 166, endCenter: .zero, endRadius: 306, options: [])
    context.addPath(mark.ring)
    context.setStrokeColor(white.withAlphaComponent(0.27).cgColor)
    context.setLineWidth(7)
    context.strokePath()
    context.restoreGState()

    context.rotate(by: CostLensMark.angle)
    shadow(mark.needle, 24, drop: 14, ink: color(0x000113), alpha: 0.45)
    let needle = NSBezierPath(cgPath: mark.needle)
    NSGradient(colors: [color(0x9FCEFF), color(0xD6F2FF), white])!.draw(in: needle, angle: 95)
    needle.addClip()
    let facet = NSBezierPath()
    facet.move(to: CGPoint(x: -96, y: -53))
    facet.curve(to: CGPoint(x: 306, y: 0), controlPoint1: CGPoint(x: 20, y: -8), controlPoint2: CGPoint(x: 188, y: -2))
    facet.line(to: CGPoint(x: 306, y: 96))
    facet.line(to: CGPoint(x: -96, y: 96))
    facet.close()
    NSGradient(starting: white.withAlphaComponent(0.84), ending: white)!.draw(in: facet, angle: 80)
    white.withAlphaComponent(0.58).setStroke()
    needle.lineWidth = 6
    needle.stroke()
    context.restoreGState()
}

func background() {
    let bounds = NSRect(x:0,y:0,width:620,height:350)
    NSGradient(starting:color(0xEDF3FF),ending:color(0xFFFFFF))!.draw(in:bounds, angle:90)
    func label(_ text: String, y:CGFloat, size:CGFloat, weight:NSFont.Weight, ink:Int, showMark: Bool = false) {
        let attributes: [NSAttributedString.Key:Any] = [
            .font:NSFont.systemFont(ofSize:size, weight:weight), .foregroundColor:color(ink)
        ]
        let str = NSAttributedString(string:text, attributes:attributes)
        let leading = showMark ? CostLensMark.menuSize.width + 6 : 0
        let x = round((620 - str.size().width - leading) / 2)
        if showMark, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.translateBy(x: x, y: y - 1)
            CostLensMark.drawSymbol(in: context, ink: color(ink))
            context.restoreGState()
        }
        str.draw(at: NSPoint(x: x + leading, y: y))
    }
    label("Install ChatGPT Cost Lens", y:277, size:28, weight:.bold, ink:0x15171B)
    label("Drag ChatGPT Cost Lens into Applications, then open it from there.", y:246,
          size:15, weight:.regular, ink:0x454C5B)
    let arrow = NSBezierPath()
    arrow.move(to:NSPoint(x:277,y:164))
    arrow.line(to:NSPoint(x:343,y:164))
    arrow.move(to:NSPoint(x:329,y:178))
    arrow.line(to:NSPoint(x:343,y:164))
    arrow.line(to:NSPoint(x:329,y:150))
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    color(0x1257C7).setStroke()
    arrow.stroke()
    label("Click the gauge in your menu bar to open ChatGPT Cost Lens.",
          y: 29, size: 13, weight: .medium, ink: 0x454C5B, showMark: true)
}

@main struct Artwork {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let set = output.appendingPathComponent("CostLens.iconset", isDirectory: true)
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

        for points in [16,32,128,256,512] {
            for multiplier in [1,2] {
                let name = "icon_\(points)x\(points)" + (multiplier == 2 ? "@2x" : "") + ".png"
                try draw(NSSize(width:1024,height:1024), scale:CGFloat(points * multiplier)/1024,
                         at:set.appendingPathComponent(name), icon)
            }
        }

        if CommandLine.arguments.contains("--dmg") {
            for scale in [1,2] {
                let filename = scale == 1 ? "Install.png" : "Install@2x.png"
                try draw(NSSize(width:620,height:350), scale:CGFloat(scale),
                         at:output.appendingPathComponent(filename), background)
            }
        }
    }
}
