import AppKit
import NextUpCore
import Observation
import SwiftUI

enum Motion {
    static var on: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !off }
    /// For testing the still panel.
    static let off = CommandLine.arguments.contains("--still")
    static let main = Animation.spring(response: 0.45, dampingFraction: 0.76)
}

/// What the panel shows and what you can do with it.
@Observable final class PanelModel {
    private(set) var shown = Snapshot()
    private(set) var now = Date()
    private(set) var place = Place.mac
    private(set) var open: String?
    private(set) var loaded = false
    /// Counts the times the headset came free, each worth a small nod.
    private(set) var nods = 0
    /// How new rows come in: beside a tab change, back from tomorrow, or already there when the panel opens.
    enum Arrival { case plain, side(CGFloat), back(String), there }
    private(set) var arrival = Arrival.plain
    private(set) var kicks: [Elastic.Kick] = []
    /// The sessions that changed sides last.
    private(set) var crossing = Set<String>()
    /// The row being swiped and how far it has gone.
    private(set) var pulled: (id: String, x: CGFloat)?
    @ObservationIgnored var hovered: String?
    @ObservationIgnored let ledger = Ledger()
    /// The newest list, while the panel is closed or still catching up. Drawing it for nobody would only cost power.
    @ObservationIgnored private var newest: (list: Snapshot, at: Date)?
    /// You have closed the panel before, so `shown` is what you saw then.
    @ObservationIgnored private var seen = false
    /// The panel hangs from the icon: 0 is folded into it, 1 is open.
    var unfolded: CGFloat = 0
    var icon = CGRect(x: 200, y: 0, width: 40, height: 18)
    var maxHeight: CGFloat = 1000
    var isOpen = false
    /// The panel can be seen, also while it folds. Its rows exist only then, because they take more memory than all the rest.
    var onScreen = false
    /// Set by the panel's window: opens a link and puts the panel away.
    @ObservationIgnored var follow: (URL) -> Void = { _ in }
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored var options: () -> Void = {}
    private var store: Store

    // Learning where the app lives
    var lessonIsOn: Bool { store.lesson.isOn }
    /// The open panel says where it lives.
    private(set) var teaching = false
    /// The menu bar has a place for the tab.
    var hasRoom = true
    func taught() { try? store.taught() }
    func foundTab() { try? store.foundTab() }

    // The day
    private(set) var today = false
    private(set) var lanes: [Lane] = []
    private(set) var scale = DayScale([], now: Date(), width: DaySize.track)
    /// How much of the day is drawn, from 0 to 1.
    private(set) var sweep: CGFloat = 1
    /// The moment under the pointer.
    private(set) var look: Date?
    /// The lane chosen with the keyboard.
    private(set) var picked: String?
    private var dayRead: [Lane]?
    /// When the Mac last woke up.
    @ObservationIgnored var awake = Date.distantPast
    @ObservationIgnored var wantsDay: () -> Void = {}

    init(store: Store = Store()) { self.store = store }

    // MARK: What is on it

    var left: [TurnItem] {
        let hidden = store.hidden(now: now)
        return shown.items.filter { !hidden.contains($0.id) }
    }
    var mine: [TurnItem] { left.filter { $0.place == place } }
    var stops: Int { left.count { $0.kind == .agent } }
    /// For the menu bar, which is always up to date.
    var badge: (stops: Int, cantTell: Bool, working: Bool) {
        let s = newest?.list ?? shown, hidden = store.hidden(now: newest?.at ?? now)
        return (s.items.count { $0.kind == .agent && !hidden.contains($0.id) }, Self.cantTell(s), !s.working.isEmpty)
    }
    var laterCount: Int { store.hidden(now: now).count }
    var cantTell: Bool { Self.cantTell(shown) }
    private static func cantTell(_ s: Snapshot) -> Bool { s.problems.contains { $0.contains("sessions") } }

    var title: String { today ? "Today" : stops > 0 ? "Your turn" : cantTell ? "Can’t tell" : "When you have time" }
    var status: String {
        if today {
            if cantTell { return "Can’t read Claude sessions" }
            if lanes.isEmpty { return "" }
            return look.map { Day.sentence(lanes, at: $0) } ?? "Agents worked \(Times.length(lanes.reduce(0) { $0 + $1.total(.work) }))"
        }
        if stops > 0 { return stops == 1 ? "1 agent has stopped" : "\(stops) agents have stopped" }
        return cantTell || !loaded ? "" : "No agent is stopped"
    }
    /// What the header, the footer and the line about where it lives leave for the rows.
    private var room: CGFloat { maxHeight - PanelView.fixedHeight - (teaching ? hasRoom ? 30 : 49 : 0) }
    /// Too many rows for the screen: closed ones then keep to one line, so the agents stay in view.
    var tight: Bool {
        let rows = CGFloat(mine.count), agents = CGFloat(shown.working.count)
        return rows * 81 + agents * 46 + 190 > room
    }
    /// Even one-line rows don't fit. Notes that no agent waits on then fold into one line, so the agents stay in view.
    var folds: Bool {
        guard place == .mac, stops > 0, !unfoldsNotes, mine.count > stops else { return false }
        return CGFloat(mine.count) * 62 + CGFloat(shown.working.count) * 27 + 200 > room
    }
    /// You asked to see them.
    private(set) var unfoldsNotes = false
    func showNotes() { move { unfoldsNotes = true } }
    /// The rows you can see.
    var rows: [TurnItem] { folds ? mine.filter { $0.kind == .agent } : mine }

    /// A line above the rows: what could not be read, or where the device is.
    var strip: String? { shown.problems.isEmpty ? loaded ? shown.about(place, now: now) : nil : shown.problems.joined(separator: ". ") + "." }

    func count(_ p: Place) -> Int { left.count { $0.place == p } }

    enum Entry: Identifiable {
        case strip(String), item(TurnItem, head: Bool, last: Bool), more(Int), none, heading(String), agent(WorkingAgent)
        case axis, lane(Lane)
        var isAgent: Bool { if case .agent = self { true } else { false } }
        var id: String {
            switch self {
            case .strip: "strip"
            // The session, not the question: the same row goes on to the agents' side when you answer.
            case .item(let i, _, _): i.session ?? i.id
            case .more: "more"
            case .none: "none"
            case .heading: "heading"
            case .agent(let a): a.session
            case .axis: "axis"
            // The same row as in the list, so it travels to its place in the day.
            case .lane(let l): l.session
            }
        }
    }

    var entries: [Entry] {
        guard onScreen else { return [] }
        if today {
            if lanes.isEmpty { return [.strip(dayRead == nil ? "Reading today’s sessions" : "No agent has worked today.")] }
            return [.axis] + lanes.map(Entry.lane)
        }
        var out: [Entry] = []
        let rows = rows, hidden = mine.count - rows.count
        if let strip { out.append(.strip(strip)) }
        for (n, i) in rows.enumerated() {
            let first = i.kind == .note && stops > 0 && place == .mac && (n == 0 || rows[n - 1].kind == .agent)
            out.append(.item(i, head: first, last: n == rows.count - 1 && hidden == 0))
        }
        if hidden > 0 { out.append(.more(hidden)) }
        if rows.isEmpty { out.append(.none) }
        out.append(.heading(shown.working.isEmpty ? (shown.problems.contains("Can’t read Claude sessions") ? "Claude’s own list can’t be read right now" : "No agent is working") : "Agents have it"))
        return out + shown.working.map(Entry.agent)
    }

    // MARK: What you do

    func move(_ how: Arrival = .plain, _ change: () -> Void) {
        arrival = how
        guard Motion.on, isOpen else { change(); return }
        let before = ledger.now
        withAnimation(Motion.main, change)
        DispatchQueue.main.async { self.push(from: before) }
    }

    /// Bends the edge as each row that changed sides reaches it.
    private func push(from a: Ledger.Page) {
        let b = ledger.now, now = Date()
        for (id, row) in b.rows {
            guard let was = a.rows[id], let t = Elastic.meeting(row: was, to: row, edge: a.edge, to: b.edge) else { continue }
            kick(row.top >= b.edge ? 480 : -480, at: now.addingTimeInterval(t))
        }
    }

    func kick(_ speed: Double, at time: Date) {
        guard Motion.on else { return }
        kicks.append(.init(at: time, speed: speed))
        DispatchQueue.main.asyncAfter(deadline: .now() + time.timeIntervalSinceNow + Elastic.rest + 0.05) {
            self.kicks.removeAll { Date().timeIntervalSince($0.at) > Elastic.rest }
        }
    }

    func show(_ s: Snapshot, at time: Date) {
        // Something you moved to tomorrow is back.
        let back = store.later.contains { $0.until <= time }
        if back { try? store.tidy(now: time) }
        // A closed panel only needs its number, and one that catches up with what you last saw shows the newest list after that.
        if newest != nil || (loaded && !isOpen) { newest = (s, time); changed(); return }
        let same = s == shown
        // Times are shown in minutes, so they needn't follow every reading.
        guard !same || !loaded || back || time.timeIntervalSince(now) > 5 else { return }
        now = time
        if today, same { remake() }
        guard !same || !loaded else { changed(); return }
        let before = open
        let next = before.flatMap { self.next(after: $0) }
        if shown.uses[.headset] != nil, s.uses[.headset] == nil, isOpen { nods += 1 }
        crossing = place == .mac && !today ? Self.crossed(shown, s) : []
        move {
            shown = s
            loaded = true
            if today { remake() }
            if let before, !mine.contains(where: { $0.id == before }) {
                open = mine.contains { $0.id == next } ? next : mine.first?.id
            } else if before == nil, !isOpen { open = mine.first?.id }
        }
        changed()
    }

    func pick(_ p: Place) {
        guard p != place || today else { return }
        if p == place { flip(); return }
        let order = Place.allCases
        move(.side(order.firstIndex(of: p)! > order.firstIndex(of: place)! ? 1 : -1)) { today = false; look = nil; place = p; open = mine.first?.id }
    }

    func step(_ by: Int) {
        let order = Place.allCases, i = order.firstIndex(of: place)! + by
        if order.indices.contains(i) { pick(order[i]) }
    }

    func toggle(_ i: TurnItem) { move { open = open == i.id ? nil : i.id } }

    func moveOpen(_ by: Int) {
        if today {
            guard !lanes.isEmpty else { return }
            let at = lanes.firstIndex { $0.id == picked }
            picked = lanes[at.map { min(max($0 + by, 0), lanes.count - 1) } ?? (by > 0 ? 0 : lanes.count - 1)].id
            return
        }
        guard !rows.isEmpty else { return }
        let at = rows.firstIndex { $0.id == open }
        let to = at.map { min(max($0 + by, 0), rows.count - 1) } ?? (by > 0 ? 0 : rows.count - 1)
        move { open = rows[to].id }
    }

    func go(_ l: Lane) { if let u = l.opens { follow(u) } }
    func go(_ a: WorkingAgent) { if let u = a.opens { follow(u) } }
    func go(_ i: TurnItem) { if let u = i.opens { follow(u) } }

    func goOpen() {
        if today { if let l = lanes.first(where: { $0.id == picked }) { go(l) }; return }
        if let i = mine.first(where: { $0.id == open }) { go(i) }
    }

    func putOff(_ i: TurnItem) {
        let next = open == i.id ? next(after: i.id) : open
        move { try? store.putOff(i.id, now: now); open = next }
        changed()
    }

    func putOffOpen() { if !today, let i = mine.first(where: { $0.id == open }) { putOff(i) } }

    func undo() {
        guard !today, let id = store.later.last?.id else { return }
        let i = shown.items.first { $0.id == id }
        move(i.map { $0.place == place ? .back($0.id) : .side($0.place == .mac || place == .phone ? -1 : 1) } ?? .plain) {
            _ = try? store.undo()
            if let i { place = i.place; open = id }
        }
        changed()
    }

    // MARK: The day

    func flip() {
        hovered = nil
        // Drawn from the first moment on, as the rows arrive.
        if !today, Motion.on { sweep = 0 }
        move {
            today.toggle()
            look = nil
            picked = nil
            crossing = []
            remake()
        }
        if today { wantsDay(); replay() }
    }

    func day(_ read: [Lane], at time: Date) {
        let first = dayRead == nil
        dayRead = read
        guard today else { return }
        guard first else { remake(); return }
        move { remake() }
        replay()
    }

    private func remake() {
        lanes = Day.lanes(dayRead ?? [], shown, now: now, awake: awake)
        scale = DayScale(lanes, now: now, width: DaySize.track)
    }

    /// Draws the day from its start to now.
    private func replay() {
        guard dayRead != nil else { return }
        guard Motion.on else { sweep = 1; return }
        DispatchQueue.main.async { withAnimation(.timingCurve(0.4, 0, 0.3, 1, duration: 1.15).delay(0.12)) { self.sweep = 1 } }
    }

    /// Where the lanes are in the window.
    @ObservationIgnored var dayFrame = CGRect.zero
    func pointer(_ at: CGPoint) {
        guard today else { return }
        let inside = at.y < dayFrame.maxY
        look(inside ? CGPoint(x: at.x - dayFrame.minX, y: at.y - dayFrame.minY) : nil)
    }

    /// The pointer is over a place in the day, or has left it.
    func look(_ at: CGPoint?) {
        guard today, !lanes.isEmpty, let at, at.y > 4 + DaySize.air, at.x > DaySize.left - 6, at.x < DaySize.left + DaySize.track + 6 else { if look != nil { look = nil }; return }
        // The line stands on whole points, so a smaller move changes nothing.
        let to = scale.date((at.x - DaySize.left).rounded())
        if look != to { look = to }
    }

    /// The same with the arrow keys, five minutes at a time.
    func lookOn(_ by: Int) {
        guard !lanes.isEmpty else { return }
        let to = min((look ?? now).addingTimeInterval(Double(by) * 300), now)
        // Past now, it lets go.
        look = by > 0 && (look == nil || to >= now) ? nil : max(to, scale.from)
    }

    // MARK: Swiping a row to tomorrow

    static let far: CGFloat = 96

    func pull(_ id: String, _ x: CGFloat) {
        let past = (pulled?.x ?? 0) > Self.far
        let to = x <= 0 ? 0 : x < 110 ? x : 110 + (x - 110) * 0.45
        pulled = (id, to)
        if past != (to > Self.far) { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }

    func release() {
        guard let p = pulled else { return }
        guard p.x > Self.far, let i = shown.items.first(where: { $0.id == p.id }) else {
            withAnimation(Motion.on ? Motion.main : nil) { pulled = (p.id, 0) } completion: { if self.pulled?.x == 0 { self.pulled = nil } }
            return
        }
        guard Motion.on else { pulled = nil; putOff(i); return }
        withAnimation(.timingCurve(0.4, 0, 0.9, 0.6, duration: 0.19)) { pulled = (p.id, 460) } completion: {
            self.putOff(i)
            self.pulled = nil
        }
    }

    /// Two fingers moved over a row. Returns whether the row took it.
    func swipe(_ dx: CGFloat, began: Bool, ended: Bool) -> Bool {
        if began { swiping = hovered.map { ($0, 0) } }
        guard var s = swiping else { return false }
        if ended { swiping = nil; release(); return true }
        s.1 += dx
        swiping = s
        pull(s.0, s.1)
        return true
    }
    @ObservationIgnored private var swiping: (String, CGFloat)?

    /// The next stopped agent, then anything else.
    private func next(after id: String) -> String? {
        let rows = rows
        guard let at = rows.firstIndex(where: { $0.id == id }) else { return rows.first?.id }
        let rest = Array(rows[(at + 1)...] + rows[..<at])
        return (rest.first { $0.kind == .agent } ?? rest.first)?.id
    }

    func opening(maxHeight: CGFloat) {
        self.maxHeight = maxHeight
        if let n = newest {
            // Start from what you last saw, then let the turns that changed hands since then change hands in front of you.
            if Motion.on, seen, n.at.timeIntervalSince(now) < 12 * 3600, !Self.crossed(shown, n.list).isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    guard self.isOpen, let s = self.newest?.list else { return }
                    self.newest = nil
                    self.show(s, at: Date())
                }
            } else {
                newest = nil
                shown = n.list
            }
            now = Date()
        }
        isOpen = true
        if !onScreen { arrival = .there }
        onScreen = true
        teaching = lessonIsOn
        if open == nil || !mine.contains(where: { $0.id == open }) { open = mine.first?.id }
    }

    func closing() {
        isOpen = false
        if let newest { shown = newest.list }
        newest = nil
        pulled = nil
        seen = true
    }

    /// Once nobody can see it, the panel goes back to its first page.
    func hidden() {
        onScreen = false
        today = false
        look = nil
        unfoldsNotes = false
        teaching = false
    }

    /// Sessions that went from you to their agent, or back.
    static func crossed(_ a: Snapshot, _ b: Snapshot) -> Set<String> {
        func yours(_ s: Snapshot) -> Set<String> { Set(s.items.compactMap(\.session)) }
        func theirs(_ s: Snapshot) -> Set<String> { Set(s.working.map(\.session)) }
        return yours(a).intersection(theirs(b)).union(theirs(a).intersection(yours(b)))
    }
}
