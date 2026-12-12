// Draws the app icon: a sheet of paper with a typewritten "J".
// Usage: swift Scripts/make_icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let fontURL = URL(fileURLWithPath: "Resources/Fonts/CourierPrime-Bold.ttf")
CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Rounded square background (warm off-white), per macOS icon grid.
    let inset = s * 0.1
    let bg = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = s * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.set()
    NSColor(srgbRed: 0.97, green: 0.95, blue: 0.90, alpha: 1).setFill()
    NSBezierPath(roundedRect: bg, xRadius: s * 0.18, yRadius: s * 0.18).fill()
    NSShadow().set()

    // Paper sheet.
    let paper = NSRect(x: s * 0.27, y: s * 0.2, width: s * 0.46, height: s * 0.6)
    NSColor.white.setFill()
    NSBezierPath(rect: paper).fill()
    NSColor.black.withAlphaComponent(0.12).setStroke()
    let border = NSBezierPath(rect: paper)
    border.lineWidth = max(1, s * 0.004)
    border.stroke()

    // Typed lines.
    NSColor.black.withAlphaComponent(0.22).setFill()
    for (i, w) in [0.30, 0.34, 0.26].enumerated() {
        NSBezierPath(rect: NSRect(x: s * 0.33, y: s * (0.33 - Double(i) * 0.045), width: s * w, height: s * 0.012)).fill()
    }

    // The letter.
    let font = NSFont(name: "CourierPrime-Bold", size: s * 0.3) ?? .boldSystemFont(ofSize: s * 0.3)
    let j = NSAttributedString(string: "J", attributes: [.font: font, .foregroundColor: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.11, alpha: 1)])
    let size = j.size()
    j.draw(at: NSPoint(x: (s - size.width) / 2, y: s * 0.42))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
