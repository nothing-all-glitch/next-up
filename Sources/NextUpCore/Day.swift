import Foundation

/// When a working agent has been silent for too long.
public enum Quiet {
    /// One command can run for ten minutes at most, so a silence of twelve is almost never just a slow command.
    public static let limit: TimeInterval = 12 * 60
    /// A turn that was silent for this long had been cut off, by quitting Claude for example.
    static let cutOff: TimeInterval = 2 * 3600

    /// The start of the silence, or nothing while it is still short. Sleep of the Mac doesn't count.
    static func since(_ wrote: Date, awake: Date, now: Date) -> Date? {
        let from = max(wrote, awake)
        return now.timeIntervalSince(from) >= limit ? from : nil
    }
}

/// What a session was doing from one moment to another.
public struct Stretch: Equatable, Sendable {
    /// `command` is a command that ran on after its agent had stopped.
    public enum Kind: Sendable { case work, quiet, wait, command }
    public var kind: Kind, from: Date, to: Date
    public init(_ kind: Kind, _ from: Date, _ to: Date) { self.kind = kind; self.from = from; self.to = to }
    public var length: TimeInterval { to.timeIntervalSince(from) }
}

/// One session's day.
public struct Lane: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case waiting(Date), working(Date), quiet(Date), background(Background, Date), ended(Date) }
    public var id: String { session }
    public var session: String, project: String, title: String
    public var opens: URL?
    public var maker = Maker.claude
    public var past: [Stretch] = []
    /// What its helpers and its commands did, whatever the agent itself was doing.
    var helpers: [Stretch] = [], commands: [Stretch] = []
    public var state = State.ended(.distantPast)

    public init(session: String, project: String, title: String, opens: URL?, maker: Maker = .claude, past: [Stretch] = []) {
        self.session = session; self.project = project; self.title = title; self.opens = opens; self.maker = maker; self.past = past
    }

    public func at(_ d: Date) -> Stretch? { past.last { $0.from <= d && d <= $0.to } }
    /// How long it had been waiting at that moment, from the question itself, even when that was yesterday.
    public func waited(at d: Date) -> TimeInterval? {
        guard let s = at(d), s.kind == .wait else { return nil }
        if case .waiting(let asked) = state, s == past.last { return d.timeIntervalSince(min(asked, s.from)) }
        return d.timeIntervalSince(s.from)
    }
    /// The work as the eye takes it in: breaks of a few minutes don't cut it into crumbs.
    public var blocks: [Stretch] {
        past.filter { $0.kind == .work }.reduce(into: []) { out, s in
            if let l = out.last, s.from.timeIntervalSince(l.to) <= 10 * 60 { out[out.count - 1].to = s.to } else { out.append(s) }
        }
    }
    public func total(_ k: Stretch.Kind) -> TimeInterval { past.filter { $0.kind == k }.reduce(0) { $0 + $1.length } }
}

/// Turns a session's messages into stretches of work and of waiting.
struct Diary {
    enum Beat: Equatable {
        case prompt, card, cut
        /// `helpers` are calls that hand work to another agent, and `results` the calls that came back. While a helper
        /// works, the silence of this agent says nothing.
        case wrote(helpers: [String] = [], results: [String] = [])
        case done(asks: Bool)
    }
    private var past: [Stretch] = []
    private var began: Date?, last: Date?, asked: Date?
    /// The helpers that haven't come back yet.
    private var helpers = Set<String>()

    mutating func note(_ b: Beat, at t: Date) {
        // Some records are copies of older ones. A helper's result can also be dated a moment too early.
        if let last, t < last {
            if case .wrote(_, let back) = b { helpers.subtract(back) }
            return
        }
        let before = last
        last = t
        // One closing message can be written in parts.
        if began == nil, case .done(let asks) = b, let before, t.timeIntervalSince(before) < 60, past.last?.kind == .work {
            past[past.count - 1].to = t
            if asks { asked = t }
            return
        }
        if let a = asked { past.append(Stretch(.wait, a, t)); asked = nil }
        if let start = began, let before {
            let gap = t.timeIntervalSince(before)
            if gap > Quiet.cutOff || (gap > Quiet.limit && helpers.isEmpty) {
                past.append(Stretch(.work, start, before))
                if gap <= Quiet.cutOff { past.append(Stretch(.quiet, before, t)) }
                began = t
            }
        } else if b == .cut { return } else { began = t }
        switch b {
        case .wrote(let new, let back): helpers.formUnion(new); helpers.subtract(back)
        case .prompt: helpers = []
        case .card: close(t); asked = t
        case .done(let asks): close(t); asked = asks ? t : nil
        case .cut: close(t)
        }
    }

    private mutating func close(_ t: Date) {
        if let began { past.append(Stretch(.work, began, t)) }
        began = nil
        helpers = []
    }

    /// Everything since a moment. A question that still waits isn't in it, because the live list knows that better.
    func stretches(since start: Date) -> [Stretch] {
        var all = past
        if let began, let last { all.append(Stretch(.work, began, last)) }
        return Self.tidy(all, since: start)
    }

    /// Fills the time in which the agent itself did nothing: first with the work of its helpers, then with its commands.
    /// What waits for you stays on top.
    static func layer(_ own: [Stretch], helpers: [Stretch], commands: [Stretch], since start: Date) -> [Stretch] {
        guard !helpers.isEmpty || !commands.isEmpty else { return own }
        let quiet = own.filter { $0.kind == .quiet }, busy = own.filter { $0.kind != .quiet }
        let work = minus(joined(helpers), busy), all = busy + work + minus(quiet, work)
        return tidy((all + minus(joined(commands), all)).sorted { $0.from < $1.from }, since: start)
    }

    /// Several at the same time count once.
    private static func joined(_ all: [Stretch]) -> [Stretch] {
        all.sorted { $0.from < $1.from }.reduce(into: []) { out, s in
            if let l = out.last, s.from <= l.to { out[out.count - 1].to = max(l.to, s.to) } else { out.append(s) }
        }
    }

    private static func minus(_ all: [Stretch], _ cut: [Stretch]) -> [Stretch] {
        cut.reduce(all) { left, c in
            left.flatMap { s in
                c.to <= s.from || c.from >= s.to ? [s] : [Stretch(s.kind, s.from, c.from), Stretch(s.kind, c.to, s.to)].filter { $0.to > $0.from }
            }
        }
    }

    static func tidy(_ all: [Stretch], since start: Date) -> [Stretch] {
        var out: [Stretch] = []
        for var s in all where s.to > start {
            s.from = max(s.from, start)
            // A question answered at once, or a session that only opened its eyes.
            if s.length < (s.kind == .wait ? 20 : 5), out.last.map({ $0.kind != s.kind }) ?? false { continue }
            if let l = out.last, l.kind == s.kind, s.from.timeIntervalSince(l.to) < 60 { out[out.count - 1].to = max(l.to, s.to) } else { out.append(s) }
        }
        return out
    }
}

/// Follows one file as it grows, so each part is read once.
struct Tail {
    private(set) var diary = Diary()
    private var at: UInt64?

    mutating func follow(_ file: URL, since start: Date, beat: (Data) -> (Diary.Beat, Date)?) {
        guard let h = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd() else { return }
        if let a = at, a > size { self = Tail() }
        var here = at ?? Self.place(h, size, start, beat), chunk = 4_000_000
        while here < size {
            let done: Bool = autoreleasepool {
                try? h.seek(toOffset: here)
                guard let data = try? h.read(upToCount: chunk), !data.isEmpty else { return true }
                guard let end = data.withUnsafeBytes({ $0.lastIndex(of: 0x0A) }) else {
                    // Either a line that is still being written, or one longer than was read.
                    if data.count < chunk { return true }
                    chunk *= 4
                    return false
                }
                Self.lines(data, upTo: end + 1) { if let (b, t) = beat($0) { diary.note(b, at: t) }; return true }
                here += UInt64(end + 1)
                return false
            }
            if done { break }
        }
        at = here
    }

    /// Hands over the lines one by one, without copying, until told to stop. Most of a transcript is not messages.
    private static func lines(_ data: Data, upTo end: Int, _ each: (Data) -> Bool) {
        data.withUnsafeBytes { b in
            guard let base = b.baseAddress else { return }
            var from = 0
            while from < end {
                let to = memchr(base + from, 0x0A, end - from).map { UnsafeRawPointer($0) - base } ?? end
                if to > from || from == 0, !each(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + from), count: to - from, deallocator: .none)) { return }
                from = to + 1
            }
        }
    }

    /// Goes back from the end until the messages are older than the start of the day.
    private static func place(_ h: FileHandle, _ size: UInt64, _ start: Date, _ beat: (Data) -> (Diary.Beat, Date)?) -> UInt64 {
        let step: UInt64 = 4_000_000
        var from = size
        while from > step {
            from -= step
            let found: UInt64? = autoreleasepool {
                try? h.seek(toOffset: from)
                guard let data = try? h.read(upToCount: Int(step)) else { return nil }
                var first: Int?, old = false
                Self.lines(data, upTo: data.count) { line in
                    // The first line is cut off at its start.
                    guard first != nil else { first = line.count + 1; return true }
                    guard let (_, t) = beat(line) else { return true }
                    old = t < start
                    return false
                }
                return old ? from + UInt64(first!) : nil
            }
            if let found { return found }
        }
        return 0
    }
}

/// Reads what every session did today. It has its own readers, so that a long first read holds nothing else up.
public actor DayReader {
    private let claude: ClaudeSessions
    private let codex: CodexReader
    private let names: Names
    private var tails: [String: Tail] = [:]
    private var logs: [String: CommandLog] = [:]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, names: Names = .standard) {
        claude = ClaudeSessions(home: home)
        codex = CodexReader(home: home, names: names)
        self.names = names
    }

    public func read(now: Date = Date()) async -> [Lane] {
        let start = Day.start(now)
        var out: [Lane] = [], used = Set<String>()
        func past(_ file: URL, _ beat: (Data) -> (Diary.Beat, Date)?) -> [Stretch] {
            guard modified(file) > start else { return [] }
            used.insert(file.path)
            tails[file.path, default: Tail()].follow(file, since: start, beat: beat)
            return tails[file.path]!.diary.stretches(since: start)
        }
        for r in (try? claude.allRecords()) ?? [] where now.timeIntervalSince(r.activity) < TurnRules.window {
            var l = Lane(session: r.id, project: names.project(cwd: r.cwd, title: r.title), title: r.title, opens: URL(string: "claude://claude.ai/epitaxy/\(r.id)"))
            if r.activity > start, let f = claude.transcript(r) {
                var log = logs[f.path] ?? CommandLog()
                l.past = past(f) { log.note($0); return Transcript.beat($0) }
                logs[f.path] = log
                l.commands = log.past
                // One that had finished before today can still have a newer date, so its facts decide.
                for h in Helper.files(beside: f) where modified(h.says) > start && (modified(h.facts) > start || json(h.facts)?["finished"] as? Bool != true) {
                    l.helpers += past(h.says, Transcript.sign).filter { $0.kind == .work }
                }
            }
            out.append(l)
        }
        for t in await codex.recent(now: now) {
            var l = t.lane
            l.past = past(t.file, CodexReader.beat)
            out.append(l)
        }
        tails = tails.filter { used.contains($0.key) }
        logs = logs.filter { used.contains($0.key) }
        return out
    }
}

public enum Day {
    /// A day runs from four in the morning, so that working past midnight doesn't cut it in two.
    public static func start(_ now: Date, calendar: Calendar = .current) -> Date {
        let four = calendar.date(bySettingHour: 4, minute: 0, second: 0, of: now) ?? now
        return four <= now ? four : calendar.date(byAdding: .day, value: -1, to: four) ?? four
    }

    /// What was going on at one moment.
    public static func sentence(_ lanes: [Lane], at d: Date) -> String {
        let kinds = lanes.compactMap { $0.at(d)?.kind }
        let parts = [(Stretch.Kind.work, "working"), (.quiet, "quiet"), (.wait, "waiting")].compactMap { k, words in
            let n = kinds.count { $0 == k }
            return n > 0 ? "\(n) \(words)" : nil
        }
        return parts.isEmpty ? "Nothing going on" : parts.joined(separator: ", ")
    }

    /// Joins what was read of the day with what the live list says right now, in the order in which they first worked.
    /// A session that did nothing today isn't in it, also when it still waits for you. The list has it.
    /// `awake` is when the Mac last woke up. Agents don't work while it sleeps.
    public static func lanes(_ read: [Lane], _ s: Snapshot, now: Date, awake: Date = .distantPast) -> [Lane] {
        let start = start(now)
        let waits = Dictionary(s.items.compactMap { i in i.kind == .agent ? i.session.map { ($0, i) } : nil }, uniquingKeysWith: { a, _ in a })
        let works = Dictionary(s.working.map { ($0.session, $0) }, uniquingKeysWith: { a, _ in a })
        let out: [Lane] = read.compactMap { l in
            var l = l
            let end = l.past.last?.to ?? start
            if let i = waits[l.session] {
                l.state = .waiting(i.since)
                let from = max(i.since, start, end)
                if now > from { l.past.append(Stretch(.wait, from, now)) }
                l.past = Diary.layer(Diary.tidy(l.past, since: start), helpers: l.helpers, commands: l.commands, since: start)
                guard l.total(.work) > 0 else { return nil }
            } else if let a = works[l.session], let b = a.background {
                l.state = .background(b, a.since)
                if case .helpers = b {
                    let from = max(a.since, l.helpers.map(\.to).max() ?? a.since, awake)
                    if now > from { l.helpers.append(Stretch(.work, from, now)) }
                } else if now > a.since { l.commands.append(Stretch(.command, a.since, now)) }
                l.past = Diary.layer(l.past, helpers: l.helpers, commands: l.commands, since: start)
            } else if let a = works[l.session] {
                l.state = a.quiet.map(Lane.State.quiet) ?? .working(a.since)
                let from = max(a.since, start, end, awake), upTo = max(from, a.quiet ?? now)
                if upTo > from { l.past.append(Stretch(.work, from, upTo)) }
                if now > upTo { l.past.append(Stretch(.quiet, upTo, now)) }
                l.past = Diary.layer(Diary.tidy(l.past, since: start), helpers: l.helpers, commands: l.commands, since: start)
            } else {
                l.past = Diary.layer(l.past, helpers: l.helpers, commands: l.commands, since: start)
                guard l.total(.work) >= 30 else { return nil }
                l.state = .ended(end)
            }
            return l
        }
        // The order stays the same all day, and reads from the top left to the bottom right.
        func rank(_ l: Lane) -> (Date, String) { (l.past.first { $0.kind == .work }?.from ?? works[l.session]?.since ?? now, l.id) }
        return out.sorted { rank($0) < rank($1) }
    }
}

/// Places the times of a day across the panel. Hours in which no agent worked are folded into a narrow strip.
public struct DayScale: Equatable, Sendable {
    public struct Piece: Equatable, Sendable { public var from: Date, to: Date, left: Double, right: Double, folded: Bool }
    public private(set) var pieces: [Piece] = []
    public let width: Double
    public static let foldWidth = 12.0
    static let foldsOver: TimeInterval = 90 * 60

    public init(_ lanes: [Lane], now: Date, width: Double) {
        self.width = width
        let busy = lanes.flatMap(\.past).filter { $0.kind == .work || $0.kind == .quiet }.sorted { $0.from < $1.from }
        // At least an hour, so that a day that has just begun isn't one huge block.
        let first = min(busy.first?.from ?? now, now.addingTimeInterval(-3600))
        var cuts: [(Date, Date, Bool)] = [], open = first, end = first
        func reach(_ from: Date) {
            // A little of the empty time stays on both sides of a fold.
            let a = end.addingTimeInterval(300), b = from == now ? now : from.addingTimeInterval(-300)
            guard from.timeIntervalSince(end) > Self.foldsOver else { return }
            cuts.append((open, a, false)); cuts.append((a, b, true)); open = b
        }
        for s in busy { reach(s.from); end = max(end, s.to) }
        reach(now)
        if now > open { cuts.append((open, now, false)) }
        // A few minutes in the night would push the real day aside. They aren't worth the room.
        let work = busy.filter { $0.kind == .work }
        func amount(until d: Date) -> TimeInterval { work.filter { $0.to <= d }.reduce(0) { $0 + $1.length } }
        while cuts.count > 2, amount(until: cuts[0].1) < amount(until: now) / 10 { cuts.removeFirst(2) }
        let folds = Double(cuts.count { $0.2 }) * Self.foldWidth
        let shown = cuts.filter { !$0.2 }.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) }
        var x = 0.0
        for (a, b, folded) in cuts {
            let w = folded ? Self.foldWidth : b.timeIntervalSince(a) / max(shown, 1) * (width - folds)
            pieces.append(Piece(from: a, to: b, left: x, right: x + w, folded: folded))
            x += w
        }
    }

    public var from: Date { pieces.first?.from ?? .distantPast }

    public func x(_ d: Date) -> Double {
        guard let p = pieces.first(where: { d <= $0.to }) else { return width }
        return p.left + min(max(d.timeIntervalSince(p.from) / max(p.to.timeIntervalSince(p.from), 1), 0), 1) * (p.right - p.left)
    }

    public func date(_ x: Double) -> Date? {
        guard let p = pieces.first(where: { x <= $0.right }) ?? pieces.last else { return nil }
        return p.from.addingTimeInterval(min(max((x - p.left) / max(p.right - p.left, 0.001), 0), 1) * p.to.timeIntervalSince(p.from))
    }

    /// Round times that have room for their label.
    public func ticks(calendar: Calendar = .current) -> [(Date, Double)] {
        guard let p = pieces.filter({ !$0.folded }).max(by: { $0.right - $0.left < $1.right - $1.left }), p.right > p.left else { return [] }
        let perPoint = p.to.timeIntervalSince(p.from) / (p.right - p.left)
        // A whole hour is only a number, "14", and needs less room than "14:30".
        let step = [15, 30, 60, 120, 180, 240].map { Double($0) * 60 }.first { $0 / perPoint >= ($0 < 3600 ? 44 : 26) } ?? 6 * 3600
        let zero = calendar.startOfDay(for: from)
        var out: [(Date, Double)] = []
        for p in pieces where !p.folded {
            var t = zero.addingTimeInterval((p.from.timeIntervalSince(zero) / step).rounded(.up) * step)
            while t <= p.to { out.append((t, x(t))); t += step }
        }
        // Clear of the edges, and of the mark that each fold has.
        let folds = pieces.filter(\.folded).map { ($0.left + $0.right) / 2 }
        return out.filter { t in t.1 > 6 && t.1 < width - 6 && !folds.contains { abs($0 - t.1) < 18 } }
    }
}
