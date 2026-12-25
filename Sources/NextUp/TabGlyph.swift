import SwiftUI

/// The folder tab that stands for Next Up, drawn on a 22 by 18 grid. It fills up as things wait for you.
nonisolated enum TabGlyph {
    static let outline: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 2.5, y: 15.5))
        p.addArc(tangent1End: CGPoint(x: 2.5, y: 2.5), tangent2End: CGPoint(x: 11, y: 2.5), radius: 2.7)
        p.addArc(tangent1End: CGPoint(x: 19.5, y: 2.5), tangent2End: CGPoint(x: 19.5, y: 15.5), radius: 2.7)
        p.addLine(to: CGPoint(x: 19.5, y: 15.5))
        p.closeSubpath()
        return p
    }()

    /// `level` is how far down the surface sits: 0 is full. `phase` moves the wave by whole lengths.
    static func water(level: CGFloat, phase: CGFloat) -> Path {
        var p = Path()
        let y = 2 + level
        var x = -phase.truncatingRemainder(dividingBy: 1) * 22
        p.move(to: CGPoint(x: x, y: y))
        for i in 0..<4 {
            p.addQuadCurve(to: CGPoint(x: x + 11, y: y), control: CGPoint(x: x + 5.5, y: y + (i.isMultiple(of: 2) ? -1.5 : 1.5)))
            x += 11
        }
        p.addLine(to: CGPoint(x: x, y: 24))
        p.addLine(to: CGPoint(x: -22, y: 24))
        p.closeSubpath()
        return p
    }
}

/// The small tab beside a working agent. The system moves the water by itself, so an open panel costs almost nothing.
struct WorkingGlyph: NSViewRepresentable {
    var moving: Bool
    var color: Color
    func makeNSView(context: Context) -> GlyphView { GlyphView() }
    func updateNSView(_ v: GlyphView, context: Context) { v.show(color: NSColor(color).cgColor, moving: moving) }
    func sizeThatFits(_: ProposedViewSize, nsView: GlyphView, context: Context) -> CGSize? { GlyphView.size }
}

final class GlyphView: NSView {
    static let size = CGSize(width: 18, height: 14.7)
    private let line = CAShapeLayer(), tank = CALayer(), water = CAShapeLayer(), edge = CAShapeLayer()

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        let fit = CGAffineTransform(scaleX: Self.size.width / 22, y: Self.size.height / 18)
        line.path = TabGlyph.outline.applying(fit).cgPath
        line.fillColor = nil
        line.lineWidth = 1.4
        line.lineJoin = .round
        edge.path = line.path
        water.path = TabGlyph.water(level: 7, phase: 0).applying(fit).cgPath
        tank.mask = edge
        tank.addSublayer(water)
        layer?.addSublayer(tank)
        layer?.addSublayer(line)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func show(color: CGColor, moving: Bool) {
        line.strokeColor = color
        water.fillColor = color
        guard moving != (water.animation(forKey: "flow") != nil) else { return }
        guard moving else { water.removeAnimation(forKey: "flow"); return }
        let a = CABasicAnimation(keyPath: "transform.translation.x")
        a.fromValue = 0
        a.toValue = -Self.size.width
        a.duration = 2.8
        a.repeatCount = .infinity
        // Slow water doesn't need every frame of a fast screen.
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        water.add(a, forKey: "flow")
    }
}
