// Native resources for the app bundle and the Finder disk image.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let set = output.appendingPathComponent("CostLens.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: 1)
}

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

func icon() {
    let tile = NSBezierPath(roundedRect:NSRect(x:100, y:100, width:824, height:824), xRadius:188, yRadius:188)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width:0, height:-21)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.set()
    color(0x112347).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:color(0x10224A),ending:color(0x387BFA))!.draw(in:tile, angle:110)
    NSColor.white.withAlphaComponent(0.27).setStroke()
    tile.lineWidth = 5
    tile.stroke()

    let lens = NSBezierPath(ovalIn:NSRect(x:244, y:340, width:477, height:477))
    color(0x0B2869).withAlphaComponent(0.46).setFill()
    lens.fill()
    NSColor.white.setStroke()
    let handle = NSBezierPath()
    handle.move(to:NSPoint(x:652, y:408))
    handle.line(to:NSPoint(x:786, y:274))
    handle.lineWidth = 84
    handle.lineCapStyle = .round
    handle.stroke()
    lens.lineWidth = 60
    lens.stroke()
    for (index, height) in [105,185,148].enumerated() {
        (index == 1 ? color(0x96DAFF) : NSColor.white).setFill()
        NSBezierPath(roundedRect:NSRect(x:356 + 93 * index, y:478, width:66, height:height),
                     xRadius:29,yRadius:29).fill()
    }
}

for points in [16,32,128,256,512] {
    for multiplier in [1,2] {
        let name = "icon_\(points)x\(points)" + (multiplier == 2 ? "@2x" : "") + ".png"
        try draw(NSSize(width:1024,height:1024), scale:CGFloat(points * multiplier)/1024,
                 at:set.appendingPathComponent(name), icon)
    }
}

func background() {
    let bounds = NSRect(x:0,y:0,width:620,height:350)
    NSGradient(starting:color(0xEDF3FF),ending:color(0xFFFFFF))!.draw(in:bounds, angle:90)
    func label(_ text: String, y:CGFloat, size:CGFloat, weight:NSFont.Weight, ink:Int) {
        let attributes: [NSAttributedString.Key:Any] = [
            .font:NSFont.systemFont(ofSize:size, weight:weight), .foregroundColor:color(ink)
        ]
        let str = NSAttributedString(string:text, attributes:attributes)
        str.draw(at:NSPoint(x:round((620-str.size().width)/2),y:y))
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
    label("Look for ChatGPT Cost Lens in your Mac’s menu bar.",y:29,size:13,weight:.medium,ink:0x454C5B)
}
if CommandLine.arguments.contains("--dmg") {
    for scale in [1,2] {
        let filename = scale == 1 ? "Install.png" : "Install@2x.png"
        try draw(NSSize(width:620,height:350), scale:CGFloat(scale),
                 at:output.appendingPathComponent(filename), background)
    }
}
