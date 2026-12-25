import NextUpCore
import SwiftUI

struct PanelView: View {
    nonisolated static let width: CGFloat = 440
    /// The header and the footer, which don't scroll.
    static let fixedHeight: CGFloat = 143 + 65
    static let fixedToday: CGFloat = 64 + 65
    private var lesson: CGFloat { model.teaching ? (model.hasRoom ? 30 : 49) : 0 }
    var model: PanelModel
    @Environment(\.colorScheme) private var scheme
    @State private var scrolled = ScrollPosition(edge: .top)
    private var p: Palette { scheme == .dark ? .dark : .light }
    private var side: Palette.Side { Self.side(model, p) }
    static func side(_ m: PanelModel, _ p: Palette) -> Palette.Side { m.stops > 0 ? p.strong : p.pale }

    var body: some View {
        VStack(spacing: 0) {
            header.zIndex(1)
            UpTo(limit: model.maxHeight - (model.today ? Self.fixedToday : Self.fixedHeight) - lesson) {
                ScrollView {
                    let entries = model.entries
                    Sides(ledger: model.ledger) {
                        FieldView(kicks: model.kicks, color: side.field).layoutValue(key: Sides.Key.self, value: .field)
                        ForEach(entries) { e in
                            EntryView(entry: e, model: model, p: p, side: side)
                                // Moves as one piece, with whatever appears inside it.
                                .geometryGroup()
                                .layoutValue(key: Sides.Name.self, value: e.id)
                                .zIndex(model.crossing.contains(e.id) ? 1 : 0)
                                .transition(arriving(e, entries))
                        }
                    }
                    .overlay { if model.today { DayLines(model: model, p: p) } }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.dayFrame = $0 }
                }
                .scrollPosition($scrolled)
                .onChange(of: model.today) { scrolled.scrollTo(edge: .top) }
                .scrollBounceBehavior(.basedOnSize)
            }
            footer
        }
        .frame(width: Self.width)
        .background(p.base)
        .font(.system(size: 14))
        .lineHeight(.exact(points: 19))
    }

    fileprivate static var swap: AnyTransition {
        Motion.on ? .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.08)), removal: .opacity.animation(.linear(duration: 0.08))) : .identity
    }

    private func arriving(_ e: PanelModel.Entry, _ all: [PanelModel.Entry]) -> AnyTransition {
        guard Motion.on else { return .identity }
        let n = Double(all.firstIndex { $0.id == e.id } ?? 0)
        let into: AnyTransition = switch model.arrival {
        case .side(let s) where !e.isAgent: .offset(x: s * 44).combined(with: .opacity).animation(Motion.main.delay(n * 0.026))
        case .back(e.id): .offset(x: Self.width)
        case .there: .identity
        default: .opacity.animation(.easeOut(duration: 0.24))
        }
        return .asymmetric(insertion: into, removal: .opacity.animation(.linear(duration: 0.07)))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(model.title).font(.system(size: 28, weight: .bold)).tracking(-0.5).lineHeight(.exact(points: 32))
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize()
                    // Between the list and the day, one title makes way before the other comes.
                    .id(model.today).transition(Self.swap)
                Spacer(minLength: 10)
                StatusLine(model: model, p: p)
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
            // In the day, the tabs fold away and leave their space to the lanes.
            tabs.frame(height: model.today ? 0 : 79, alignment: .top)
                .mask { Rectangle().padding(EdgeInsets(top: -14, leading: -12, bottom: model.today ? 0 : -1, trailing: -12)) }
                .allowsHitTesting(!model.today).accessibilityHidden(model.today)
        }
        .padding(EdgeInsets(top: 18, leading: 12, bottom: 0, trailing: 12))
        .foregroundStyle(p.ink)
        .background { Rectangle().slowly(side.head) }
    }

    private var tabs: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 4) {
                ForEach(Place.allCases, id: \.self) { _ in
                    UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10).slowly(side.tab)
                }
            }
            .frame(height: 79)
            FolderTab().slowly(side.field).frame(width: 156, height: 80)
                .offset(x: -10 + CGFloat(Place.allCases.firstIndex(of: model.place)!) * 140)
            HStack(spacing: 4) {
                ForEach(Place.allCases, id: \.self) { TabButton(place: $0, model: model, p: p) }
            }
        }
        .frame(height: 79, alignment: .top)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(p.line2).frame(height: 1)
            if model.teaching {
                Text(model.hasRoom ? "Next Up lives in the menu bar, up here." : "There’s no room for its tab in the menu bar. Open Next Up with Cmd+Space.")
                    .fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 11)
            }
            HStack(spacing: 18) {
                Text(foot).fontWeight(.regular).monospacedDigit().foregroundStyle(p.sec2)
                Spacer(minLength: 0)
                if model.laterCount > 0, !model.today {
                    Button { model.undo() } label: { Text("Undo").frame(height: 36).contentShape(Rectangle()) }
                }
                Button { model.flip() } label: { Text(model.today ? "Back to the list" : "Today").contentTransition(.identity).frame(height: 36).contentShape(Rectangle()) }
                Button { model.options() } label: { Text("Options").frame(height: 36).contentShape(Rectangle()) }
            }
            .buttonStyle(Press())
            .fontWeight(.semibold)
            .frame(height: 36)
            .padding(EdgeInsets(top: 6, leading: 0, bottom: 8, trailing: 0))
        }
        .foregroundStyle(p.ink2)
        .padding(EdgeInsets(top: 14, leading: 20, bottom: 0, trailing: 20))
    }

    private var foot: String {
        if model.laterCount > 0 { return "\(model.laterCount) moved to tomorrow" }
        return model.loaded ? "Checked at \(Times.at(model.now, model.now))" : "Reading your sessions"
    }
}

/// On its own, because it follows the pointer through the day and the rest of the panel doesn't.
private struct StatusLine: View {
    var model: PanelModel
    var p: Palette
    var body: some View {
        if !model.status.isEmpty { Text(model.status).monospacedDigit().foregroundStyle(p.sec).contentTransition(.numericText()).id(model.today).transition(PanelView.swap) }
    }
}

private struct TabButton: View {
    var place: Place
    var model: PanelModel
    var p: Palette
    private var on: Bool { model.place == place }
    private var label: String { switch place { case .mac: "At the Mac"; case .headset: "Headset on"; case .phone: "Phone in hand" } }
    private var kind: DeviceShape.Kind { switch place { case .mac: .laptop; case .headset: .headset; case .phone: .phone } }

    var body: some View {
        let n = model.count(place)
        Button { model.pick(place) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    DeviceShape(kind: kind, awake: on ? 1 : 0).fill().frame(width: 46, height: 32)
                        .keyframeAnimator(initialValue: 0.0, trigger: place == .headset && Motion.on ? model.nods : 0) { v, up in
                            v.offset(y: -6 * up).rotationEffect(.degrees(5 * up))
                        } keyframes: { _ in
                            CubicKeyframe(1, duration: 0.22)
                            SpringKeyframe(0, duration: 0.5, spring: Spring(response: 0.3, dampingRatio: 0.5))
                        }
                    Spacer(minLength: 0)
                    Text("\(n)").font(.system(size: 28, weight: .bold)).monospacedDigit().lineHeight(.exact(points: 32)).frame(height: 32)
                        .contentTransition(.numericText(value: Double(n)))
                }
                Text(label).fontWeight(on ? .bold : .regular).lineLimit(1).contentTransition(.identity)
            }
            .padding(EdgeInsets(top: 11, leading: 12, bottom: 12, trailing: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(p.ink)
        .accessibilityLabel("\(label), \(n) \(n == 1 ? "item" : "items")")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One line of the panel. An answered question keeps its place in the list of views and only changes its looks.
struct EntryView: View {
    var entry: PanelModel.Entry
    var model: PanelModel
    var p: Palette
    var side: Palette.Side

    var body: some View {
        // One container for both looks. Without it the layout takes them for two rows, and nothing travels.
        ZStack(alignment: .topLeading) { content }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            // A crossing row takes the colour of the side it joins: a strip of white through the yellow, or the reverse.
            .background { if model.crossing.contains(entry.id) { (entry.isAgent ? p.base : side.field).padding(.vertical, entry.isAgent ? -5 : 0) } }
            .layoutValue(key: Sides.Key.self, value: part)
    }

    private var part: Sides.Part {
        switch entry { case .heading: .heading; case .agent: .agent; default: .yours }
    }

    @ViewBuilder private var content: some View {
        switch entry {
        case .strip(let s): Text(s).fontWeight(.semibold).foregroundStyle(p.ink).padding(EdgeInsets(top: 12, leading: 0, bottom: 11, trailing: 0))
        case .item(let i, let head, let last): ItemRow(item: i, head: head, last: last, model: model, p: p, side: side).transition(.fade(0.09))
        case .more(let n):
            Button { model.showNotes() } label: {
                Text(n == 1 ? "Show 1 note that can wait" : "Show \(n) notes that can wait").fontWeight(.semibold).foregroundStyle(p.ink)
                    .padding(EdgeInsets(top: 12, leading: 0, bottom: 4, trailing: 0)).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        case .none: Text(model.loaded ? "Nothing left here today." : "").foregroundStyle(p.ink).padding(EdgeInsets(top: 18, leading: 0, bottom: 10, trailing: 0))
        case .heading(let s): Text(s).fontWeight(.bold).foregroundStyle(p.ink2).accessibilityAddTraits(.isHeader)
        case .agent(let a):
            Button { model.go(a) } label: { AgentRow(agent: a, now: model.now, moving: model.isOpen, tight: model.tight && !model.folds, p: p).contentShape(Rectangle()) }
                .buttonStyle(.plain).transition(.fade(0.09))
        case .axis: DayAxis(model: model, p: p)
        case .lane(let l): LaneRow(lane: l, model: model, p: p).transition(.fade(0.09))
        }
    }
}

private struct ItemRow: View {
    var item: TurnItem
    var head: Bool, last: Bool
    var model: PanelModel
    var p: Palette
    var side: Palette.Side
    @State private var hover = false
    private var isOpen: Bool { model.open == item.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if head { Text("No agent is waiting on this").foregroundStyle(p.sec).padding(.top, 12) }
            Button { model.toggle(item) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 16) {
                        HStack(spacing: 5) {
                            Text(item.project).fontWeight(.bold)
                            // Most agents here are Claude's, so only the others are named.
                            if item.maker != .claude { Text("in \(item.maker.rawValue)").foregroundStyle(p.sec).fixedSize() }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                        // Rolls to the exact time under the pointer.
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(Times.ago(item.since, model.now)).frame(height: 19)
                            Text("since \(Times.at(item.since, model.now))").frame(height: 19)
                        }
                        .fontWeight(.semibold).monospacedDigit().fixedSize()
                        .offset(y: hover ? -19 : 0)
                        .animation(Motion.on ? .timingCurve(0.2, 0.85, 0.25, 1, duration: 0.3) : nil, value: hover)
                        .frame(height: 19, alignment: .top)
                        .clipped()
                    }
                    Text(item.ask).lineLimit(isOpen ? 3 : model.tight ? 1 : 2).contentTransition(.identity).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 11)
                .contentShape(Rectangle())
                .geometryGroup()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.project)\(item.maker == .claude ? "" : " in \(item.maker.rawValue)"). \(item.ask)")
            .accessibilityValue("Waiting \(Times.ago(item.since, model.now)), \(isOpen ? "open" : "closed")")
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    Text(item.detail).foregroundStyle(p.sec).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { model.go(item) } label: {
                            Text(item.kind == .agent ? "Open in \(item.maker.rawValue)" : "Open notes").padding(.horizontal, 16).frame(height: 36)
                                .background(p.button, in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(p.buttonInk)
                        }
                        Button { model.putOff(item) } label: {
                            Text("Tomorrow").padding(.horizontal, 14).frame(height: 36)
                                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(p.edge, lineWidth: 1) }.contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(Press())
                    .fontWeight(.semibold)
                }
                .padding(.bottom, 14)
                .transition(.fade(0.25))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .foregroundStyle(p.ink)
        .offset(x: pull)
        .background(alignment: .leading) { under }
        .clipShape(Sideways())
        .overlay(alignment: .bottom) { Rectangle().fill(p.line).frame(height: 1).opacity(last ? 0 : 1) }
        .contentShape(Rectangle())
        .onHover {
            hover = $0
            if $0 { model.hovered = item.id } else if model.hovered == item.id { model.hovered = nil }
        }
        .highPriorityGesture(DragGesture(minimumDistance: 8)
            .onChanged { g in
                if model.pulled == nil, abs(g.translation.height) > abs(g.translation.width) { return }
                model.pull(item.id, g.translation.width)
            }
            .onEnded { _ in model.release() })
        .accessibilityAction(named: "Tomorrow") { model.putOff(item) }
    }

    private var pull: CGFloat { model.pulled?.id == item.id ? model.pulled!.x : 0 }

    /// What shows beside a row as it is swiped away.
    private var under: some View {
        let far = pull > PanelModel.far
        return Text("Tomorrow").fontWeight(.bold).fixedSize().padding(.leading, 20)
            .frame(width: max(0, pull + (pull > 0 ? 6 : 0)), alignment: .leading)
            .frame(maxHeight: .infinity)
            .foregroundStyle(far ? p.buttonInk : p.ink)
            .background(far ? p.button : side.tab)
            .clipped()
            .offset(x: -20)
    }
}

private struct AgentRow: View {
    var agent: WorkingAgent
    var now: Date
    var moving: Bool, tight: Bool
    var p: Palette

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            WorkingGlyph(moving: moving && works && Motion.on, color: p.ink2).padding(.top, 2)
            Text("\(Text(agent.project).fontWeight(.semibold))\(agent.maker == .claude ? "" : " in \(agent.maker.rawValue)") \(Text(agent.doing).foregroundStyle(p.sec2))")
                .lineLimit(tight ? 1 : 2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            // Silent for too long: it may be stuck, so the row says that instead.
            if let q = agent.quiet { Text("quiet for \(Times.ago(q, now))").fontWeight(.semibold).monospacedDigit().fixedSize() }
            else { Text("\(agent.background == nil ? "working " : "")\(Times.ago(agent.since, now).replacing("now", with: ""))".trimmingCharacters(in: .whitespaces)).monospacedDigit().fixedSize() }
        }
        .foregroundStyle(p.ink2)
        .accessibilityElement(children: .combine)
    }

    /// While only a command runs, no agent does anything, and the water stands still.
    private var works: Bool { if case .commands = agent.background { false } else { agent.quiet == nil } }
}

extension AnyTransition {
    static func fade(_ seconds: Double) -> AnyTransition { Motion.on ? .opacity.animation(.easeOut(duration: seconds)) : .identity }
}

/// Cuts a row off above and below while it opens, but not at the sides, where it is swiped.
nonisolated struct Sideways: Shape {
    func path(in r: CGRect) -> Path { Path(r.insetBy(dx: -500, dy: 0)) }
}

/// Buttons give a little when pressed.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}
