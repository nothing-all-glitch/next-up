import AppKit
import SwiftUI

/// The tab in the menu bar: full with a number while agents wait, low while they work.
enum StatusIcon {
    static func image(count: String, level: CGFloat, phase: CGFloat = 0, scale: CGFloat = 1, lit: Bool = false, drop: CGFloat = 0) -> NSImage {
        let image = NSImage(size: NSSize(width: 28, height: 22), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            // Lit, the tab stands on yellow while the app shows where it lives.
            if lit {
                c.setFillColor(NSColor(Palette.light.strong.field).cgColor)
                c.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6, cornerHeight: 6, transform: nil))
                c.fillPath()
            }
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { c.endTransparencyLayer() }
            c.translateBy(x: r.midX, y: r.midY + drop)
            c.scaleBy(x: 24 / 22 * scale, y: 24 / 22 * scale)
            c.translateBy(x: -11, y: -9)
            c.setFillColor(.black)
            c.setStrokeColor(.black)
            c.addPath(TabGlyph.water(level: level, phase: phase).intersection(TabGlyph.outline).cgPath)
            c.fillPath()
            c.addPath(TabGlyph.outline.cgPath)
            c.setLineWidth(1.5)
            c.setLineJoin(.round)
            c.strokePath()
            guard !count.isEmpty else { return true }
            // The number is cut out of the filled tab, so the menu bar shows through it.
            let text = NSAttributedString(string: count, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: count.count > 1 ? 10 : 11.5, weight: .bold), .foregroundColor: NSColor.black])
            let s = text.size()
            c.setBlendMode(.destinationOut)
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            text.draw(at: NSPoint(x: 11 - s.width / 2, y: 9.2 - s.height / 2))
            c.endTransparencyLayer()
            return true
        }
        image.isTemplate = !lit
        return image
    }
}
