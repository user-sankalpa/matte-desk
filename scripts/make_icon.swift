// Draws AppIcon.iconset: an amber rounded square holding a sheet of paper with a folded corner.
// Usage: make_icon <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func shadow(_ alpha: CGFloat, _ blur: CGFloat, _ dy: CGFloat, _ scale: CGFloat) {
    let s = NSShadow()
    s.shadowColor = color(0x3a1f08, alpha); s.shadowBlurRadius = blur * scale; s.shadowOffset = NSSize(width: 0, height: dy * scale)
    s.set()
}

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let g = NSGraphicsContext.current!, k = CGFloat(px) / 1024
    g.cgContext.scaleBy(x: k, y: k)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    g.saveGraphicsState(); shadow(0.3, 24, -10, k); color(0xc07a38).setFill(); tile.fill(); g.restoreGraphicsState()
    NSGradient(starting: color(0xe9ae68), ending: color(0xa25f28))!.draw(in: tile, angle: -70)

    let l: CGFloat = 312, r: CGFloat = 712, b: CGFloat = 256, t: CGFloat = 768, f: CGFloat = 136
    let sheet = NSBezierPath()
    sheet.move(to: NSPoint(x: l, y: b)); sheet.line(to: NSPoint(x: r, y: b)); sheet.line(to: NSPoint(x: r, y: t - f))
    sheet.line(to: NSPoint(x: r - f, y: t)); sheet.line(to: NSPoint(x: l, y: t)); sheet.close()
    sheet.lineJoinStyle = .round
    g.saveGraphicsState(); shadow(0.42, 44, -18, k); color(0xfdf6e9).setFill(); sheet.fill(); g.restoreGraphicsState()
    NSGradient(starting: color(0xfffaf0), ending: color(0xf0e2ca))!.draw(in: sheet, angle: -70)

    // Grain, from a fixed random sequence so every build gives the same icon.
    g.saveGraphicsState(); sheet.addClip()
    var s: UInt32 = 7
    func rnd() -> CGFloat { s = s &* 1664525 &+ 1013904223; return CGFloat(s >> 8) / CGFloat(1 << 24) }
    for _ in 0..<1500 {
        let d = 2 + rnd() * 5
        color(rnd() < 0.6 ? 0x8a6038 : 0xffffff, 0.10 + rnd() * 0.16).setFill()
        NSBezierPath(ovalIn: NSRect(x: l + rnd() * (r - l), y: b + rnd() * (t - b), width: d, height: d)).fill()
    }
    g.restoreGraphicsState()

    let fold = NSBezierPath()
    fold.move(to: NSPoint(x: r - f, y: t)); fold.line(to: NSPoint(x: r - f, y: t - f + 22))
    fold.curve(to: NSPoint(x: r - f + 22, y: t - f), controlPoint1: NSPoint(x: r - f, y: t - f + 8), controlPoint2: NSPoint(x: r - f + 8, y: t - f))
    fold.line(to: NSPoint(x: r, y: t - f)); fold.close()
    g.saveGraphicsState(); shadow(0.35, 22, -10, k); color(0xe3cca6).setFill(); fold.fill(); g.restoreGraphicsState()
    NSGradient(starting: color(0xf8ead0), ending: color(0xd8bb8c))!.draw(in: fold, angle: -135)
    g.flushGraphics()
    return rep
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try draw(size * scale).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
