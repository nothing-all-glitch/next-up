import Foundation
import Synchronization

/// Reads Claude Code's own files. It never writes to them.
final class ClaudeSessions {
    struct Record {
        var id = "", cli = "", title = "", cwd = ""
        var archived = false
        var box: SessionFacts.Box?
        var activity = Date.distantPast, turnEdge: Date?
    }
    struct Live { var status: SessionFacts.Status; var since: Date; var pid: Int32; var started: Date }
    enum Failure: Error { case unreadable }

    let home: URL
    let alive: (Int32, Date) -> Bool
    let commands: (Int32) -> [Processes.Command]
    private var records: [String: (Date, Record?)] = [:]
    /// The folder of records has been gone through once.
    private var listed = false
    private var endings: [String: (Date, Transcript.Follow)] = [:]
    /// What was decided about each session that isn't busy, and on which facts.
    private var judged: [String: (SessionFacts, Verdict)] = [:]
    private var transcripts: [String: URL] = [:]
    /// Sessions without a transcript. Looking for one goes through every project, so it is done once a minute.
    private var missing = Set<String>()
    /// What each running command is for. The note about that can come later, so a miss counts only until the file changes.
    private var purposes: [String: (Date, String?)] = [:]

    init(home: URL, alive: @escaping (Int32, Date) -> Bool = Processes.alive, commands: @escaping (Int32) -> [Processes.Command] = Processes.commands) {
        self.home = home
        self.alive = alive
        self.commands = commands
    }

    var recordsFolder: URL { home.appending(path: "Library/Application Support/Claude/claude-code-sessions") }
    var liveFolder: URL { home.appending(path: ".claude/sessions") }
    var projectsFolder: URL { home.appending(path: ".claude/projects") }
    /// Claude Code has been used on this Mac. If its sessions can't be read then, something is wrong.
    var isUsed: Bool { [home.appending(path: ".claude"), recordsFolder].contains { FileManager.default.fileExists(atPath: $0.path) } }

    /// `changed` are the files that have changed since the last reading. Without it, everything is looked at again.
    func read(names: Names, now: Date, steps: Bool = true, awake: Date = .distantPast, changed: Set<String>? = nil) throws -> Reading {
        let live = try liveSessions()
        let all = try allRecords(changed: changed)
        defer { if changed == nil { forget(all, now: now) } }
        var items: [TurnItem] = [], working: [WorkingAgent] = []
        var uses: [Place: Use] = [:]
        for r in all where !r.archived {
            let now_ = live[r.id]
            guard now_ != nil || now.timeIntervalSince(r.activity) < TurnRules.window else { continue }
            let status = now_?.status ?? .closed
            // The stored question is enough on its own. The transcript is read only when it is missing or old.
            let end = status == .busy ? (steps ? ending(r, deep: true) : endings[r.id]?.1.ending) : r.box?.fresh == true ? nil : ending(r)
            let project = names.project(cwd: r.cwd, title: r.title)
            let link = URL(string: "claude://claude.ai/epitaxy/\(r.id)")
            if let used = end?.deviceUse, status == .busy {
                let p = Place.of(cwd: r.cwd, command: "")
                if used > uses[p]?.at ?? .distantPast { uses[p] = Use(by: project, at: used) }
            }
            let left = status == .busy ? nil : now_.flatMap { background(r, $0, now: now) }
            switch judge(r.id, SessionFacts(status: status, box: r.box, ending: end, archived: r.archived, lastActivity: r.activity), now: now) {
            case .working:
                working.append(WorkingAgent(session: r.id, project: project, doing: end?.step ?? (r.title == project ? "" : r.title), since: now_?.since ?? r.activity, opens: link,
                                            quiet: lastWrote(r, steps ? end : nil, prompted: now_?.since).flatMap { Quiet.since($0, awake: awake, now: now) }))
            case .yours(let ask, let detail):
                // Reopening a session restarts its live clock, so that dates only a prompt that is open now.
                let open = if case .waiting = status { true } else { false }
                let asked = ending(r)?.at ?? r.turnEdge ?? r.activity, since = (open ? now_?.since : nil) ?? asked
                // The same words can be asked again later, so the time belongs to the id. A question keeps the time it was
                // written, also when Claude is reopened. A permission has no time of its own there.
                let written = !open || end?.card != nil
                items.append(TurnItem(id: "claude:\(r.id):\(ask.stableHash):\(Int((written ? asked : since).timeIntervalSince1970))", kind: .agent, place: .mac, project: project, ask: ask,
                                      detail: [detail, "Asked in “\(r.title)”.", left?.what.aside ?? ""].filter { !$0.isEmpty }.joined(separator: " "),
                                      since: since, opens: link, session: r.id))
            case .quiet:
                // The agent has nothing to ask, but its session isn't over yet.
                guard let left else { break }
                var a = WorkingAgent(session: r.id, project: project, doing: left.what.words + (left.task.isEmpty ? "" : ": " + Words.clip(left.task)), since: left.since, opens: link)
                a.background = left.what
                if case .commands = left.what { a.late = now.timeIntervalSince(left.since) > 2 * 3600 }
                working.append(a)
            }
        }
        return Reading(items: items, working: working, uses: uses)
    }

    /// Most sessions are as they were a moment ago, and finding the question in a message takes longer than comparing it.
    private func judge(_ id: String, _ f: SessionFacts, now: Date) -> Verdict {
        guard f.status != .busy, now.timeIntervalSince(f.lastActivity) <= TurnRules.window else { return TurnRules.judge(f, now: now) }
        if let (old, v) = judged[id], old == f { return v }
        let v = TurnRules.judge(f, now: now)
        judged[id] = (f, v)
        return v
    }

    /// Lets go of sessions that are over, so that the app doesn't grow while it runs for weeks.
    private func forget(_ all: [Record], now: Date) {
        let kept = all.filter { !$0.archived && now.timeIntervalSince($0.activity) < 2 * TurnRules.window }
        let ids = Set(kept.map(\.id)), clis = Set(kept.map(\.cli))
        endings = endings.filter { ids.contains($0.key) }
        judged = judged.filter { ids.contains($0.key) }
        transcripts = transcripts.filter { clis.contains($0.key) }
        missing = []
        if purposes.count > 100 { purposes = [:] }
    }

    /// The sessions of the past week for the day, each with its transcript if it was active since `start`.
    func recent(names: Names, now: Date, active start: Date) -> [(lane: Lane, file: URL?)] {
        // The list has just looked for changes.
        ((try? allRecords(changed: [])) ?? []).filter { now.timeIntervalSince($0.activity) < TurnRules.window }.map { r in
            (Lane(session: r.id, project: names.project(cwd: r.cwd, title: r.title), title: r.title, opens: URL(string: "claude://claude.ai/epitaxy/\(r.id)")),
             r.activity > start ? transcript(r) : nil)
        }
    }

    /// Judges sessions as if each had just ended, for checking the rules against endings read by a person.
    func verdicts(_ ids: [String], now: Date) throws -> [String: Verdict] {
        let live = try liveSessions(), all = Dictionary(try allRecords().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(uniqueKeysWithValues: ids.compactMap { id in
            all[id].map { r in
                let status = live[id]?.status ?? .closed
                let end = (r.box?.fresh == true && status != .busy) ? nil : ending(r)
                return (id, TurnRules.judge(SessionFacts(status: status, box: r.box, ending: end, lastActivity: now), now: now))
            }
        })
    }

    /// Running sessions by desktop session id.
    func liveSessions() throws -> [String: Live] {
        var out: [String: Live] = [:]
        guard let files = try? FileManager.default.contentsOfDirectory(at: liveFolder, includingPropertiesForKeys: nil) else { throw Failure.unreadable }
        for f in files where f.pathExtension == "json" {
            guard let o = json(f), let host = o["hostSessionId"] as? String, let pid = o["pid"] as? Int else { continue }
            let started = ms(o["startedAt"]) ?? .distantPast
            guard alive(Int32(pid), started) else { continue }
            let status: SessionFacts.Status = switch o["status"] as? String {
            case "busy": .busy
            case "waiting": .waiting(o["waitingFor"] as? String ?? "")
            default: .idle
            }
            let since = (status == .busy ? ms(o["promptedAt"]) : nil) ?? ms(o["statusUpdatedAt"]) ?? started
            out[host] = Live(status: status, since: since, pid: Int32(pid), started: started)
        }
        return out
    }

    func allRecords(changed: Set<String>? = nil) throws -> [Record] {
        if listed, let changed {
            for path in changed where path.hasPrefix(recordsFolder.path) && Self.isRecord(path) { note(URL(filePath: path)) }
        } else { try list() }
        let out = records.values.compactMap(\.1)
        if !records.isEmpty, out.isEmpty { listed = false; throw Failure.unreadable }
        return out
    }

    private static func isRecord(_ path: String) -> Bool { path.hasSuffix(".json") && path[path.index(after: path.lastIndex(of: "/") ?? path.startIndex)...].hasPrefix("local_") }

    private func list() throws {
        listed = false
        let fm = FileManager.default
        // For a missing folder the enumerator is simply empty, which would look as if nothing waits.
        guard (try? fm.contentsOfDirectory(atPath: recordsFolder.path)) != nil, let walk = fm.enumerator(atPath: recordsFolder.path) else { throw Failure.unreadable }
        var seen = Set<String>()
        let folder = recordsFolder
        while let name = autoreleasepool(invoking: { walk.nextObject() as? String }) {
            guard Self.isRecord("/" + name) else { continue }
            let f = folder.appending(path: name)
            seen.insert(f.path)
            note(f)
        }
        records = records.filter { seen.contains($0.key) }
        listed = true
    }

    /// Reads one record, if it has changed.
    private func note(_ f: URL) {
        let when = modified(f)
        guard when != .distantPast else { records[f.path] = nil; return }
        guard records[f.path]?.0 != when else { return }
        let r = autoreleasepool { json(f).flatMap(Self.record) }
        // A file caught halfway through a write keeps its last good reading.
        if r == nil, records[f.path]?.1 != nil { return }
        records[f.path] = (when, r)
    }

    static func record(_ o: [String: Any]) -> Record? {
        guard let id = o["sessionId"] as? String, let cli = o["cliSessionId"] as? String else { return nil }
        var r = Record()
        r.id = id; r.cli = cli
        r.title = o["title"] as? String ?? "Untitled session"
        r.cwd = o["cwd"] as? String ?? ""
        r.archived = o["isArchived"] as? Bool ?? false
        r.activity = ms(o["lastActivityAt"]) ?? .distantPast
        r.turnEdge = ms(o["lastTurnEdgeAt"])
        if let b = o["answerBox"] as? [String: Any] {
            r.box = .init(ask: b["ask"] as? String, recap: b["recap"] as? String,
                          fresh: b["afterUuid"] as? String == o["lastAssistantUuid"] as? String)
        }
        return r
    }

    /// What still runs for a session whose agent has stopped, since when, and what for if it is only one thing.
    private func background(_ r: Record, _ l: Live, now: Date) -> (what: Background, task: String, since: Date)? {
        let helpers = transcript(r).map { Helper.running(beside: $0, since: l.started, now: now) } ?? []
        if let since = helpers.map(\.started).min() { return (.helpers(helpers.count), helpers.count == 1 ? helpers[0].task : "", since) }
        let commands = commands(l.pid)
        guard let since = commands.map(\.started).min() else { return nil }
        return (.commands(commands.count), commands.count == 1 ? purpose(commands[0].task, r) : "", since)
    }

    private func purpose(_ task: String, _ r: Record) -> String {
        guard let f = transcript(r) else { return "" }
        let when = modified(f)
        if let (at, p) = purposes[task], p != nil || at == when { return p ?? "" }
        let p = Transcript.purpose(of: task, in: f)
        purposes[task] = (when, p)
        return p ?? ""
    }

    /// The last sign of life: its own transcript, or that of an agent it started. `end` must be as new as the file.
    private func lastWrote(_ r: Record, _ end: Ending?, prompted: Date?) -> Date? {
        guard let f = transcript(r) else { return nil }
        let own = min(modified(f), end?.wrote ?? .distantFuture)
        let last = max(own, prompted ?? .distantPast)
        guard Date().timeIntervalSince(last) >= Quiet.limit else { return last }
        // Only now is it worth looking through its helpers.
        return Helper.files(beside: f).map { modified($0.says) }.reduce(last, max)
    }

    private func ending(_ r: Record, deep: Bool = false) -> Ending? {
        guard let f = transcript(r) else { return nil }
        let when = modified(f)
        if let old = endings[r.id], old.0 == when { return old.1.ending }
        let known = endings[r.id] != nil
        guard let e = endings[r.id, default: (when, .init())].1.read(f, deep: deep) else {
            if !known { endings[r.id] = nil }
            return endings[r.id]?.1.ending
        }
        endings[r.id]!.0 = when
        return e
    }

    func transcript(_ r: Record) -> URL? {
        if let f = transcripts[r.cli] { return f }
        let folder = String(r.cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let guess = projectsFolder.appending(path: "\(folder)/\(r.cli).jsonl")
        let fm = FileManager.default
        var found = fm.fileExists(atPath: guess.path) ? guess : nil
        if found == nil, missing.insert(r.cli).inserted, let all = try? fm.contentsOfDirectory(at: projectsFolder, includingPropertiesForKeys: nil) {
            found = all.lazy.map { $0.appending(path: "\(r.cli).jsonl") }.first { fm.fileExists(atPath: $0.path) }
        }
        transcripts[r.cli] = found
        return found
    }
}

func json(_ f: URL) -> [String: Any]? {
    guard let d = try? Data(contentsOf: f) else { return nil }
    return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
}

func ms(_ any: Any?) -> Date? {
    (any as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
}

func modified(_ f: URL) -> Date { stamp(f, \.st_mtimespec) }
func created(_ f: URL) -> Date { stamp(f, \.st_birthtimespec) }

private func stamp(_ f: URL, _ which: KeyPath<stat, timespec>) -> Date {
    // Ask the file system directly: a URL remembers its first answer.
    var s = stat()
    guard stat(f.path, &s) == 0 else { return .distantPast }
    return Date(timeIntervalSince1970: Double(s[keyPath: which].tv_sec) + Double(s[keyPath: which].tv_nsec) / 1e9)
}

extension String {
    /// The same in every run, unlike `hashValue`.
    var stableHash: String {
        String(utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36)
    }
}

public enum Processes {
    /// The program that was found last for each name. It mostly still runs, which saves asking all the others.
    private static let found = Mutex<[String: pid_t]>([:])

    /// Whether any program with this name in its path runs.
    public static func running(_ name: String) -> Bool {
        var path = [CChar](repeating: 0, count: 4096)
        func fits(_ pid: pid_t) -> Bool { proc_pidpath(pid, &path, UInt32(path.count)) > 0 && strcasestr(path, name) != nil }
        if let old = found.withLock({ $0[name] }), fits(old) { return true }
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let pid = pids.prefix(Int(max(0, n))).first(where: fits)
        found.withLock { $0[name] = pid }
        return pid != nil
    }

    /// True when the process still runs and is not a newer one that took over the number.
    public static func alive(_ pid: Int32, _ started: Date) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return Double(info.pbi_start_tvsec) <= started.timeIntervalSince1970 + 5
    }
}
