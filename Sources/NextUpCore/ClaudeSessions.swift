import Foundation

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
    private var endings: [String: (Date, Ending)] = [:]
    private var transcripts: [String: URL] = [:]
    /// Busy sessions whose older output has been searched for a task list, and how far that list had moved on.
    private var searched: [String: Int] = [:]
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

    func read(names: Names, now: Date, steps: Bool = true, awake: Date = .distantPast) throws -> Reading {
        let live = try liveSessions()
        let all = try allRecords()
        var items: [TurnItem] = [], working: [WorkingAgent] = []
        var uses: [Place: Use] = [:]
        for r in all where !r.archived {
            let now_ = live[r.id]
            guard now_ != nil || now.timeIntervalSince(r.activity) < TurnRules.window else { continue }
            let status = now_?.status ?? .closed
            // The stored question is enough on its own. The transcript is read only when it is missing or old.
            let end = status == .busy ? (steps ? ending(r, deep: true) : endings[r.id]?.1) : r.box?.fresh == true ? nil : ending(r)
            let project = names.project(cwd: r.cwd, title: r.title)
            let link = URL(string: "claude://claude.ai/epitaxy/\(r.id)")
            if let used = end?.deviceUse, status == .busy {
                let p = Place.of(cwd: r.cwd, command: "")
                if used > uses[p]?.at ?? .distantPast { uses[p] = Use(by: project, at: used) }
            }
            let left = status == .busy ? nil : now_.flatMap { background(r, $0, now: now) }
            switch TurnRules.judge(SessionFacts(status: status, box: r.box, ending: end, archived: r.archived, lastActivity: r.activity), now: now) {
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

    func allRecords() throws -> [Record] {
        let fm = FileManager.default
        // For a missing folder the enumerator is simply empty, which would look as if nothing waits.
        guard (try? fm.contentsOfDirectory(atPath: recordsFolder.path)) != nil,
              let walk = fm.enumerator(at: recordsFolder, includingPropertiesForKeys: [.contentModificationDateKey]) else { throw Failure.unreadable }
        var seen = Set<String>(), out: [Record] = []
        for case let f as URL in walk where f.lastPathComponent.hasPrefix("local_") && f.pathExtension == "json" {
            let when = modified(f)
            seen.insert(f.path)
            if let old = records[f.path], old.0 == when { if let r = old.1 { out.append(r) }; continue }
            let r = json(f).flatMap(Self.record)
            // A file caught halfway through a write keeps its last good reading.
            if r == nil, let old = records[f.path]?.1 { out.append(old); continue }
            records[f.path] = (when, r)
            if let r { out.append(r) }
        }
        records = records.filter { seen.contains($0.key) }
        if !seen.isEmpty, out.isEmpty { throw Failure.unreadable }
        return out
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
        if let old = endings[r.id], old.0 == when { return old.1 }
        let old = endings[r.id]?.1
        guard var e = Transcript.ending(of: f) else { return old }
        // Long output pushes the task list out of the part that is read. Look further back the first time, and whenever
        // the list has moved on since.
        if deep, e.step == nil, searched[r.id] != e.loose {
            searched[r.id] = e.loose
            e.step = Transcript.step(in: f)
        }
        e.step = e.step ?? old?.step
        e.deviceUse = e.deviceUse ?? old?.deviceUse
        endings[r.id] = (when, e)
        return e
    }

    func transcript(_ r: Record) -> URL? {
        if let f = transcripts[r.cli] { return f }
        let folder = String(r.cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let guess = projectsFolder.appending(path: "\(folder)/\(r.cli).jsonl")
        let fm = FileManager.default
        var found = fm.fileExists(atPath: guess.path) ? guess : nil
        if found == nil, let all = try? fm.contentsOfDirectory(at: projectsFolder, includingPropertiesForKeys: nil) {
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
    /// Whether any program with this name in its path runs.
    public static func running(_ name: String) -> Bool {
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var path = [CChar](repeating: 0, count: 4096)
        return pids.prefix(Int(max(0, n))).contains { pid in
            proc_pidpath(pid, &path, UInt32(path.count)) > 0 && String(cString: path).localizedCaseInsensitiveContains(name)
        }
    }


    /// True when the process still runs and is not a newer one that took over the number.
    public static func alive(_ pid: Int32, _ started: Date) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return Double(info.pbi_start_tvsec) <= started.timeIntervalSince1970 + 5
    }
}
