import NextUpCore
import SwiftUI
import Synchronization

/// The selected tab, which runs into the yellow field below it.
nonisolated struct FolderTab: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 80))
            p.addCurve(to: CGPoint(x: 10, y: 70), control1: CGPoint(x: 6, y: 80), control2: CGPoint(x: 10, y: 76))
            p.addArc(tangent1End: CGPoint(x: 10, y: 0), tangent2End: CGPoint(x: 40, y: 0), radius: 10)
            p.addArc(tangent1End: CGPoint(x: 146, y: 0), tangent2End: CGPoint(x: 146, y: 40), radius: 10)
            p.addLine(to: CGPoint(x: 146, y: 70))
            p.addCurve(to: CGPoint(x: 156, y: 80), control1: CGPoint(x: 146, y: 76), control2: CGPoint(x: 150, y: 80))
            p.closeSubpath()
        }
    }
}

/// Your side of the panel. Its lower edge is where the turn changes hands.
nonisolated struct Field: Shape {
    var bend: CGFloat = 0
    func path(in r: CGRect) -> Path {
        Path { p in
            // Reaches up past the top so that scrolling never shows a gap under the tabs.
            p.move(to: CGPoint(x: 0, y: -600))
            p.addLine(to: CGPoint(x: r.width, y: -600))
            p.addLine(to: CGPoint(x: r.width, y: r.height))
            p.addQuadCurve(to: CGPoint(x: 0, y: r.height), control: CGPoint(x: r.width / 2, y: r.height + 2 * bend))
            p.closeSubpath()
        }
    }
}

extension Shape {
    /// Fills with a colour that changes slowly, while the shape itself moves at the speed of everything else.
    func slowly(_ color: Color) -> some View {
        animation(Motion.on ? .easeInOut(duration: 0.8) : nil) { $0.foregroundStyle(color) }
    }
}

/// The field with its living edge. It draws only while the edge moves.
struct FieldView: View {
    var kicks: [Elastic.Kick]
    var color: Color
    var body: some View {
        TimelineView(.animation(paused: kicks.isEmpty)) { t in
            Field(bend: Elastic.bend(kicks, at: t.date)).slowly(color)
        }
    }
}

/// Where everything was last placed, so the edge can be pushed at the moment a row reaches it.
nonisolated final class Ledger: Sendable {
    struct Page { var rows: [String: Elastic.Span] = [:]; var edge = 0.0 }
    private let page = Mutex(Page())
    var now: Page { page.withLock { $0 } }
    func write(_ p: Page) { page.withLock { $0 = p } }
}

/// Stacks your rows on the yellow field, then the edge, then the agents. One layout holds both sides, so a row that
/// changes sides travels across instead of vanishing and reappearing.
nonisolated struct Sides: Layout {
    enum Part: Equatable { case field, yours, heading, agent }
    struct Key: LayoutValueKey { static let defaultValue = Part.yours }
    struct Name: LayoutValueKey { static let defaultValue = "" }
    var ledger: Ledger?

    private func arrange(_ width: CGFloat, _ views: Subviews) -> (tops: [CGFloat], edge: CGFloat, height: CGFloat) {
        var y: CGFloat = 4, edge: CGFloat = 0, tops: [CGFloat] = []
        var agents = 0
        for v in views {
            let part = v[Key.self]
            if part == .field { tops.append(0); continue }
            if part == .heading { y += 12; edge = y; y += 14 }
            if part == .agent { y += agents == 0 ? 10 : 8; agents += 1 }
            tops.append(y)
            y += v.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        return (tops, edge, edge == 0 ? y + 8 : y)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 440
        return CGSize(width: w, height: arrange(w, subviews).height)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(b.width, subviews)
        var page = Ledger.Page(edge: a.edge)
        for (v, y) in zip(subviews, a.tops) {
            let field = v[Key.self] == .field
            let p = ProposedViewSize(width: b.width, height: field ? a.edge : nil)
            v.place(at: CGPoint(x: b.minX, y: b.minY + y), proposal: p)
            if ledger != nil, !field { page.rows[v[Name.self]] = .init(top: y, height: v.sizeThatFits(p).height) }
        }
        ledger?.write(page)
    }
}

/// As tall as its content up to a limit, after which the content scrolls.
nonisolated struct UpTo: Layout {
    var limit: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 440
        return CGSize(width: w, height: min(limit, subviews.first?.sizeThatFits(ProposedViewSize(width: w, height: nil)).height ?? 0))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: b.origin, proposal: ProposedViewSize(b.size))
    }
}
