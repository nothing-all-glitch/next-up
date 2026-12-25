import SwiftUI

/// A laptop, a headset and a phone on a 46 by 32 grid. Each rests until its tab is chosen, then wakes: the lid opens,
/// the headset levels, the phone stands up.
nonisolated struct DeviceShape: Shape {
    enum Kind { case laptop, headset, phone }
    var kind: Kind
    /// 0 at rest, 1 awake.
    var awake: CGFloat
    var animatableData: CGFloat { get { awake } set { awake = newValue } }

    func path(in r: CGRect) -> Path {
        let rest = 1 - awake
        var p = Path()
        switch kind {
        case .laptop:
            let lean = tan(-16 * CGFloat.pi / 180) * rest
            p.addPath(Self.lid, transform: around(23, 26, CGAffineTransform(a: 1, b: 0, c: lean, d: 1, tx: 0, ty: 0).concatenating(.init(scaleX: 1, y: 1 - 0.64 * rest))))
            p.addPath(Self.base)
        case .headset:
            p.addPath(Self.goggles, transform: around(23, 18, CGAffineTransform(rotationAngle: -13 * .pi / 180 * rest).concatenating(.init(translationX: 0, y: 5 * rest))))
        case .phone:
            p.addPath(Self.phone, transform: around(12.5, 16, CGAffineTransform(rotationAngle: 78 * .pi / 180 * rest).concatenating(.init(translationX: 3 * rest, y: 7 * rest))))
        }
        return p
    }

    private func around(_ x: CGFloat, _ y: CGFloat, _ t: CGAffineTransform) -> CGAffineTransform {
        CGAffineTransform(translationX: -x, y: -y).concatenating(t).concatenating(.init(translationX: x, y: y))
    }

    private static let lid: Path = {
        Path { p in
            p.addPath(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3).path(in: CGRect(x: 7, y: 3, width: 32, height: 23)))
        }.subtracting(Path(roundedRect: CGRect(x: 10, y: 6, width: 26, height: 16), cornerRadius: 1))
    }()

    private static let base = UnevenRoundedRectangle(bottomLeadingRadius: 2.8, bottomTrailingRadius: 2.8).path(in: CGRect(x: 2, y: 26, width: 42, height: 4))

    private static let goggles: Path = {
        let front = Path { p in
            p.move(to: CGPoint(x: 12, y: 5))
            p.addArc(tangent1End: CGPoint(x: 42, y: 5), tangent2End: CGPoint(x: 42, y: 20), radius: 8)
            p.addArc(tangent1End: CGPoint(x: 42, y: 27.5), tangent2End: CGPoint(x: 31.5, y: 27.5), radius: 8)
            p.addLine(to: CGPoint(x: 31.5, y: 27.5))
            p.addCurve(to: CGPoint(x: 23, y: 22.5), control1: CGPoint(x: 27.5, y: 27.5), control2: CGPoint(x: 26.7, y: 22.5))
            p.addCurve(to: CGPoint(x: 14.5, y: 27.5), control1: CGPoint(x: 19.3, y: 22.5), control2: CGPoint(x: 18.5, y: 27.5))
            p.addArc(tangent1End: CGPoint(x: 4, y: 27.5), tangent2End: CGPoint(x: 4, y: 12), radius: 8)
            p.addArc(tangent1End: CGPoint(x: 4, y: 5), tangent2End: CGPoint(x: 12, y: 5), radius: 8)
            p.closeSubpath()
        }
        let shine = Path { $0.addArc(center: CGPoint(x: 13.8, y: 14.8), radius: 4.5, startAngle: .degrees(187), endAngle: .degrees(263), clockwise: false) }
            .strokedPath(StrokeStyle(lineWidth: 2.2, lineCap: .round))
        var all = front.subtracting(shine)
        all.addRect(CGRect(x: 1, y: 12.5, width: 3.6, height: 8))
        all.addRect(CGRect(x: 41.4, y: 12.5, width: 3.6, height: 8))
        return all
    }()

    private static let phone: Path = {
        var p = Path(roundedRect: CGRect(x: 4, y: 1, width: 17, height: 30), cornerRadius: 3.5)
            .subtracting(Path(roundedRect: CGRect(x: 6.5, y: 3.5, width: 12, height: 25), cornerRadius: 1.5))
        p.addEllipse(in: CGRect(x: 11.2, y: 5.2, width: 2.6, height: 2.6))
        return p
    }()
}
