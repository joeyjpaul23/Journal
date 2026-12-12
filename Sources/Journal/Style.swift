import AppKit
import SwiftUI

enum Style {
    /// Small, Medium, Large.
    static let sizes: [CGFloat] = [14, 17, 23]
    static let defaultSize: CGFloat = 17
    static let pageWidth: CGFloat = 680

    static func font(size: CGFloat = defaultSize) -> NSFont {
        NSFont(name: "CourierPrime-Regular", size: size)
            ?? NSFont(name: "Courier New", size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func ui(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "CourierPrime-Bold" : "CourierPrime-Regular", size: size)
    }

    static var paragraph: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 6
        return p
    }

    static var defaultAttributes: [NSAttributedString.Key: Any] {
        [.font: font(), .foregroundColor: colors[0].color, .paragraphStyle: paragraph]
    }

    struct Ink {
        let name: String
        let color: NSColor
        init(_ name: String, _ hex: UInt32) {
            self.name = name
            color = NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                            green: CGFloat((hex >> 8) & 0xFF) / 255,
                            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    /// Ink colours, a little muted so they look like they came out of a ribbon.
    static let colors: [Ink] = [
        Ink("Black", 0x1C1C1C),
        Ink("Graphite", 0x8A8A8A),
        Ink("Red", 0xB8312F),
        Ink("Orange", 0xD2691E),
        Ink("Green", 0x2E7D4F),
        Ink("Blue", 0x1F4E9C),
        Ink("Purple", 0x6B3FA0),
    ]

    static func sameColor(_ a: NSColor?, _ b: NSColor) -> Bool {
        guard let a = a?.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.02
            && abs(a.greenComponent - b.greenComponent) < 0.02
            && abs(a.blueComponent - b.blueComponent) < 0.02
    }
}
