import Foundation

/// Where you need to be to deal with something.
public enum Place: String, CaseIterable, Codable, Sendable {
    case mac, headset, phone

    /// Which device an agent means by "the device": the headset in a VR project, the phone in any other.
    static func of(cwd: String, command: String) -> Place {
        let p = cwd.lowercased()
        return p.contains("quest") || p.contains("vr") ? .headset : .phone
    }
}

/// Who last sent a command to a device, and when.
public struct Use: Equatable, Sendable {
    public var by: String, at: Date
    public init(by: String, at: Date) { self.by = by; self.at = at }
}

/// Which app the agent runs in.
public enum Maker: String, Equatable, Sendable {
    case claude = "Claude", codex = "Codex"
}

/// One thing that is your turn.
public struct TurnItem: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// An agent has stopped until you answer.
        case agent
        /// Written in a project's notes. No agent is stopped by it.
        case note
    }
    public var id: String
    public var kind: Kind
    public var place: Place
    public var project: String
    public var ask: String
    public var detail: String
    public var since: Date
    public var opens: URL?
    /// The session behind it, which stays the same when the turn passes to the agent.
    public var session: String?
    public var maker = Maker.claude

    public init(id: String, kind: Kind, place: Place, project: String, ask: String, detail: String, since: Date, opens: URL?, session: String? = nil, maker: Maker = .claude) {
        self.id = id; self.kind = kind; self.place = place; self.project = project
        self.ask = ask; self.detail = detail; self.since = since; self.opens = opens; self.session = session; self.maker = maker
    }
}

/// An agent that is working and doesn't need you.
public struct WorkingAgent: Identifiable, Equatable, Sendable {
    public var id: String { session }
    public var session: String
    public var project: String
    public var doing: String
    public var since: Date
    public var opens: URL?
    public var maker = Maker.claude
    /// When it last wrote anything, once that is too long ago.
    public var quiet: Date?
    /// Set when the agent itself has stopped and only this goes on.
    public var background: Background?
    /// It has run for so long that it probably never ends, like a local server.
    public var late = false

    public init(session: String, project: String, doing: String, since: Date, opens: URL?, maker: Maker = .claude, quiet: Date? = nil) {
        self.session = session; self.project = project; self.doing = doing; self.since = since; self.opens = opens; self.maker = maker; self.quiet = quiet
    }
}

/// What one source said, or why it couldn't be read.
public struct Reading: Equatable, Sendable {
    public var items: [TurnItem] = []
    public var working: [WorkingAgent] = []
    /// Shown to you instead of a false zero.
    public var problem: String?
    public var uses: [Place: Use] = [:]
    public init(items: [TurnItem] = [], working: [WorkingAgent] = [], uses: [Place: Use] = [:], problem: String? = nil) {
        self.items = items; self.working = working; self.uses = uses; self.problem = problem
    }
}

/// Everything the panel shows, read at one moment.
public struct Snapshot: Equatable, Sendable {
    public var items: [TurnItem] = []
    public var working: [WorkingAgent] = []
    public var problems: [String] = []
    public var uses: [Place: Use] = [:]
    public var devices = DeviceState.unknown

    public init(_ readings: [Reading] = [], devices: DeviceState = .unknown) {
        self.devices = devices
        for r in readings { uses.merge(r.uses) { $0.at > $1.at ? $0 : $1 } }
        problems = readings.compactMap(\.problem)
        // Agents that have stopped come first, the longest wait at the top.
        items = readings.flatMap(\.items).sorted { ($0.kind == .agent ? 0 : 1, $0.since, $0.id) < ($1.kind == .agent ? 0 : 1, $1.since, $1.id) }
        working = readings.flatMap(\.working).sorted { ($0.late ? 1 : 0, $0.since, $0.id) < ($1.late ? 1 : 0, $1.since, $1.id) }
    }

    /// One line about the headset or the phone, for its tab.
    public func about(_ p: Place, now: Date) -> String? {
        guard p != .mac else { return nil }
        guard case .seen(let all) = devices else { return "Can’t see your \(p.rawValue), because adb isn’t running." }
        guard let d = all.first(where: { $0.place == p && $0.ready }) ?? all.first(where: { $0.place == p }) ?? all.first(where: { $0.place == nil }) else { return "Your \(p.rawValue) is not connected." }
        guard d.ready else { return "Your \(d.name) needs you to allow this Mac." }
        if let u = uses[p], now.timeIntervalSince(u.at) < 1800 {
            let ago = Times.ago(u.at, now)
            return "\(u.by) is using it" + (ago == "now" ? " now." : ", last \(ago) ago.")
        }
        return "Your \(d.name) is connected\(d.link == .cable ? " by cable" : " over Wi-Fi")."
    }
}
