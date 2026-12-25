import NextUpCore
import SwiftUI

/// Sizes that the rows, the hour lines and the pointer's line share: a name, the day, and a word at the end.
nonisolated enum DaySize {
    static let side: CGFloat = 20
    static let name: CGFloat = 146, word: CGFloat = 62, gap: CGFloat = 10
    /// Where the day begins, from the left side of the panel.
    static let left = side + name + gap
    static let track = PanelView.width - left - gap - word - side
    static let air: CGFloat = 10, axis: CGFloat = 24, row: CGFloat = 42
    /// Where the rows begin, from the top of the scrolling part.
    static let top: CGFloat = 4 + air + axis
}

struct DayAxis: View {
    var model: PanelModel
    var p: Palette
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.scale.ticks, id: \.at) { t in label(Self.hour(t.at), at: t.x) }
            // Hours without any work are left out here.
            ForEach(model.scale.pieces.filter(\.folded), id: \.from) { f in label("···", at: (f.left + f.right) / 2) }
            if let look = model.look {
                Text(Times.at(look, look)).fontWeight(.semibold).foregroundStyle(p.base).frame(width: 46, height: 19)
                    .background(p.ink2, in: RoundedRectangle(cornerRadius: 5))
                    .position(x: min(max(model.scale.x(look), 23), DaySize.track - 23), y: 9)
            }
        }
        .frame(width: DaySize.track, height: DaySize.axis)
        .padding(.leading, DaySize.name + DaySize.gap)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) { Text("now").frame(height: 18) }
        .font(.system(size: 12)).monospacedDigit()
        .foregroundStyle(p.sec2)
        .padding(.top, DaySize.air)
        .accessibilityHidden(true)
    }
    private static func hour(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return c.minute == 0 ? "\(c.hour ?? 0)" : Times.at(d, d)
    }
    private func label(_ s: String, at x: Double) -> some View {
        // Makes room for the time under the pointer.
        let covered = model.look.map { abs(min(max(model.scale.x($0), 23), DaySize.track - 23) - x) < 36 } ?? false
        return Text(s).fixedSize().position(x: x, y: 9).opacity(covered ? 0 : 1)
    }
}

/// The hour lines behind one row. The rows touch, so the lines run through all of them.
struct DayGrid: View {
    var scale: DayScale
    var p: Palette
    var body: some View {
        Canvas { c, size in
            for t in scale.ticks { c.fill(Path(CGRect(x: t.x.rounded(), y: 0, width: 1, height: size.height)), with: .color(p.line2)) }
        }
    }
}

/// The line that draws the day as it passes, and the one under the pointer.
struct DayLines: View {
    var model: PanelModel
    var p: Palette
    var body: some View {
        ZStack(alignment: .topLeading) {
            SweepLine(sweep: model.sweep).fill(p.ink2)
            if let look = model.look {
                Rectangle().fill(p.ink2).frame(width: 1).offset(x: (DaySize.left + model.scale.x(look)).rounded())
            }
        }
        .padding(.top, DaySize.top - 3).padding(.bottom, 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

nonisolated struct SweepLine: Shape {
    var sweep: CGFloat
    var animatableData: CGFloat { get { sweep } set { sweep = newValue } }
    func path(in r: CGRect) -> Path {
        let at = Bars.front(sweep, DaySize.track)
        // Gone as soon as it has reached now.
        guard sweep > 0, at < DaySize.track - 1 else { return Path() }
        return Path(CGRect(x: DaySize.left + at, y: 0, width: 2, height: r.height))
    }
}

/// The stretches of one kind in a row. They grow with the line that draws the day.
nonisolated struct Bars: Shape {
    var spans: [ClosedRange<CGFloat>]
    var height: CGFloat
    var sweep: CGFloat
    var animatableData: CGFloat { get { sweep } set { sweep = newValue } }
    /// How far the line goes on past now, while the dots come up.
    static let run: CGFloat = 60

    static func front(_ sweep: CGFloat, _ width: CGFloat) -> CGFloat { min(sweep * (width + run), width) }

    func path(in r: CGRect) -> Path {
        let front = Self.front(sweep, r.width)
        return Path { q in
            for s in spans where front > s.lowerBound {
                // Even a minute of work can be seen.
                let w = max(min(front, s.upperBound) - s.lowerBound, min(4, height))
                q.addRoundedRect(in: CGRect(x: min(s.lowerBound, r.width - w), y: r.midY - height / 2, width: w, height: height), cornerSize: CGSize(width: min(3, w / 2), height: min(3, height / 2)))
            }
        }
    }
}

/// Where a wait ends: now, with you. It comes up when the line has reached it.
nonisolated struct Dot: Shape {
    var sweep: CGFloat
    var animatableData: CGFloat { get { sweep } set { sweep = newValue } }
    func path(in r: CGRect) -> Path {
        let t = min(max((sweep * (r.width + Bars.run) - r.width) / Bars.run, 0), 1)
        let size = 5 * (1 + 2.7 * pow(t - 1, 3) + 1.7 * pow(t - 1, 2))
        guard size > 0 else { return Path() }
        return Path(ellipseIn: CGRect(x: r.maxX - size, y: r.midY - size, width: 2 * size, height: 2 * size))
    }
}

struct LaneRow: View {
    var lane: Lane
    var model: PanelModel
    var p: Palette
    @State private var hover = false

    var body: some View {
        Button { model.go(lane) } label: {
            HStack(spacing: DaySize.gap) {
                VStack(alignment: .leading, spacing: 0) {
                    // Without a second line, a long name can use its room.
                    Text(lane.project).fontWeight(.bold).lineLimit(about.isEmpty ? 2 : 1)
                    if !about.isEmpty { Text(about).font(.system(size: 12)).foregroundStyle(p.sec2).lineLimit(1).frame(height: 16) }
                }
                .frame(width: DaySize.name, alignment: .leading)
                ZStack {
                    DayGrid(scale: model.scale, p: p)
                    // Something ran or was silent without the agent, up to the next block of work.
                    Bars(spans: spans(lane.past.filter { $0.kind == .quiet || $0.kind == .command }), height: 2, sweep: model.sweep).fill(p.work)
                    if let wait {
                        Bars(spans: spans([wait]), height: 2, sweep: model.sweep).fill(p.waitEdge)
                        Dot(sweep: model.sweep).fill(p.wait).stroke(p.waitEdge, lineWidth: 1.5)
                    }
                    Bars(spans: spans(lane.blocks), height: 10, sweep: model.sweep).fill(p.work)
                }
                .frame(width: DaySize.track)
                LaneWord(lane: lane, model: model, p: p)
            }
            .frame(height: DaySize.row)
            .background { RoundedRectangle(cornerRadius: 8).fill(p.line2.opacity(hover || model.picked == lane.id ? 0.7 : 0)).padding(.horizontal, -10) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(p.ink2)
        .onHover { hover = $0 }
        .accessibilityLabel("\(lane.project)\(about.isEmpty ? "" : ", \(about)")")
        .accessibilityValue("\(spoken). Worked \(Times.length(lane.total(.work))) today")
        .accessibilityHint("Opens the session")
    }

    private var about: String {
        [lane.maker == .claude ? nil : "in \(lane.maker.rawValue)", lane.title == lane.project ? nil : lane.title].compactMap(\.self).joined(separator: ", ")
    }
    /// The question that is still open. Waits that are over were your own pauses, and stay empty.
    private var wait: Stretch? { if case .waiting = lane.state, let w = lane.past.last, w.kind == .wait { w } else { nil } }
    private var spoken: String {
        let now = LaneWord.now(lane, model.now)
        return switch lane.state {
        case .waiting: "Waiting \(now)"
        case .ended: "Ended \(now)"
        default: now.prefix(1).uppercased() + now.dropFirst()
        }
    }
    private func spans(_ all: [Stretch]) -> [ClosedRange<CGFloat>] {
        all.filter { $0.to > model.scale.from }.map { let a = model.scale.x($0.from); return a...max(a, model.scale.x($0.to)) }
    }
}

/// The word at the end of a row. It is all that changes in a row while the pointer moves through the day.
private struct LaneWord: View {
    var lane: Lane
    var model: PanelModel
    var p: Palette
    var body: some View {
        Text(label).fontWeight(strong ? .semibold : .regular).foregroundStyle(strong ? p.ink2 : p.sec2).monospacedDigit().lineLimit(1)
            .frame(width: DaySize.word, alignment: .trailing)
    }
    private var strong: Bool {
        if let look = model.look { return lane.at(look)?.kind == .wait }
        return switch lane.state { case .waiting, .quiet: true; default: false }
    }
    /// A time in bold is how long it has been waiting.
    private var label: String {
        if let look = model.look {
            if let w = lane.waited(at: look) { return Times.ago(look.addingTimeInterval(-w), look) }
            return switch lane.at(look)?.kind { case .work: "working"; case .quiet: "quiet"; case .command: "running"; default: "" }
        }
        return Self.now(lane, model.now)
    }
    static func now(_ lane: Lane, _ now: Date) -> String {
        switch lane.state {
        case .waiting(let d): Times.ago(d, now)
        case .working: "working"
        case .quiet: "quiet"
        case .background(.helpers(let n), _): n == 1 ? "helper" : "helpers"
        case .background: "running"
        case .ended(let d): Times.at(d, now)
        }
    }
}
