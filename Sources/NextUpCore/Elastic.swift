import Foundation

/// The numbers behind the motion.
public enum Elastic {
    /// A push on the edge, in points per second. Down is positive.
    public struct Kick: Equatable, Sendable {
        public var at: Date, speed: Double
        public init(at: Date, speed: Double) { self.at = at; self.speed = speed }
    }

    /// After this the edge is straight again, to a tenth of a point.
    public static let rest: TimeInterval = 0.95

    /// How far the edge is bent. A spring of stiffness 430 and damping 13, solved exactly, so it needs no clock of its own
    /// and pushes simply add up.
    public static func bend(_ kicks: [Kick], at now: Date) -> Double {
        kicks.reduce(0) { sum, k in
            let t = now.timeIntervalSince(k.at)
            guard t > 0, t < rest else { return sum }
            let decay = 13.0 / 2, turn = (430 - decay * decay).squareRoot()
            // Fades out fully at the end, so the edge doesn't stop with a jump.
            return sum + k.speed / turn * exp(-decay * t) * sin(turn * t) * min(1, (rest - t) / 0.15)
        }
    }

    /// How far along the main spring is after `t` seconds.
    public static func progress(_ t: Double, response: Double = 0.45, damping z: Double = 0.76) -> Double {
        let w = 2 * Double.pi / response, d = w * (1 - z * z).squareRoot()
        return 1 - exp(-z * w * t) * (cos(d * t) + z * w / d * sin(d * t))
    }

    public struct Span: Equatable, Sendable {
        public var top: Double, height: Double
        public init(top: Double, height: Double) { self.top = top; self.height = height }
        public var bottom: Double { top + height }
    }

    /// When a row on its way to the other side touches the edge, while the edge moves too.
    public static func meeting(row a: Span, to b: Span, edge: Double, to edge2: Double, reach: Double = 6) -> Double? {
        let down = a.top < edge && b.top >= edge2, up = a.top >= edge && b.top < edge2
        guard down || up else { return nil }
        for i in 0..<120 {
            let t = Double(i) / 120, p = progress(t), e = edge + (edge2 - edge) * p
            if down, a.bottom + (b.bottom - a.bottom) * p + reach >= e { return t }
            if up, a.top + (b.top - a.top) * p - reach <= e { return t }
        }
        return nil
    }
}
