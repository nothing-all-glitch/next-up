import Foundation
import SQLite3

/// Reads Codex's list of threads and the end of each one. It never writes to them.
public actor CodexReader {
    struct Thread: Equatable { var id, title, cwd, file: String }
    enum Failure: Error { case unreadable }

    private let home: URL
    private let names: Names
    private let running: @Sendable () -> Bool
    private var list: (Date, [Thread]) = (.distantPast, [])
    private var endings: [String: (Date, Follow)] = [:]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, names: Names = .standard) {
        self.init(home: home, names: names, running: { Processes.running("codex") })
    }

    init(home: URL, names: Names, running: @escaping @Sendable () -> Bool) {
        self.home = home; self.names = names; self.running = running
    }

    /// `awake` is when the Mac last woke up.
    public func read(now: Date = Date(), awake: Date = .distantPast) -> Reading {
        let folder = home.appending(path: ".codex")
        guard FileManager.default.fileExists(atPath: folder.path) else { return Reading() }
        guard let threads = try? threads(in: folder, now: now) else { return Reading(problem: "Can’t read Codex threads") }
        if endings.count > threads.count { let ids = Set(threads.map(\.id)); endings = endings.filter { ids.contains($0.key) } }
        var r = Reading()
        for t in threads {
            let file = URL(filePath: t.file), when = modified(file)
            guard now.timeIntervalSince(when) < TurnRules.window else { continue }
            if endings[t.id]?.0 != when {
                guard endings[t.id, default: (when, .init())].1.read(file) else { endings[t.id] = nil; continue }
                endings[t.id]!.0 = when
            }
            guard var e = endings[t.id]?.1.end else { continue }
            // Without a time it can read, the file's own date is close enough. A question must not vanish over that.
            if e.at == .distantPast { e.at = when }
            let title = Words.clip(t.title.isEmpty ? "Untitled thread" : t.title, 44)
            let project = names.project(cwd: t.cwd, title: title), link = URL(string: "codex://threads/\(t.id)")
            // Codex leaves a turn open in its file when it is quit halfway, so ask whether it still runs.
            let busy = e.open && now.timeIntervalSince(when) < 1800 && running()
            let facts = SessionFacts(status: busy ? .busy : .closed, ending: e.ending, lastActivity: e.at)
            switch TurnRules.judge(facts, now: now) {
            case .working:
                r.working.append(WorkingAgent(session: "codex:\(t.id)", project: project, doing: project == title ? "" : title, since: e.at, opens: link, maker: .codex, quiet: Quiet.since(when, awake: awake, now: now)))
                if let used = e.ending.deviceUse { r.uses[Place.of(cwd: t.cwd, command: "")] = .init(by: project, at: used) }
            case .yours(let ask, _):
                r.items.append(TurnItem(id: "codex:\(t.id):\(ask.stableHash):\(Int(e.at.timeIntervalSince1970))", kind: .agent, place: .mac, project: project, ask: ask,
                                        detail: "Asked in “\(title)”.", since: e.at, opens: link, session: "codex:\(t.id)", maker: .codex))
            case .quiet: break
            }
        }
        return r
    }

    // MARK: The day

    /// The threads of the past week, each with an empty day and the file that fills it.
    func recent(now: Date) -> [(lane: Lane, file: URL)] {
        let folder = home.appending(path: ".codex")
        guard let threads = try? threads(in: folder, now: now) else { return [] }
        return threads.map { t in
            let title = Words.clip(t.title.isEmpty ? "Untitled thread" : t.title, 44)
            return (Lane(session: "codex:\(t.id)", project: names.project(cwd: t.cwd, title: title), title: title, opens: URL(string: "codex://threads/\(t.id)"), maker: .codex), URL(filePath: t.file))
        }
    }

    static func beat(_ line: Data) -> (Diary.Beat, Date)? {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let at = Transcript.date(o["timestamp"]), let p = o["payload"] as? [String: Any] else { return nil }
        switch p["type"] as? String {
        case "task_started": return (.prompt, at)
        case "turn_aborted": return (.cut, at)
        case "task_complete": return (.done(asks: Words.closingQuestion(words(p)) != nil), at)
        case "message", "reasoning", "function_call", "function_call_output", "custom_tool_call", "custom_tool_call_output", "local_shell_call": return (.wrote(), at)
        default: return nil
        }
    }

    /// Codex ends some messages with notes to its own app.
    static func words(_ p: [String: Any]) -> String {
        (p["last_agent_message"] as? String ?? "").split(separator: "\n").filter { !$0.hasPrefix("::") }.joined(separator: "\n")
    }

    // MARK: The list of threads

    private func threads(in folder: URL, now: Date) throws -> [Thread] {
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("state_") && $0.hasSuffix(".sqlite") && Int($0.dropFirst(6).dropLast(7)) != nil }
        guard let name = files.max(by: { $0.localizedStandardCompare($1) == .orderedAscending }) else { return [] }
        let db = folder.appending(path: name), wal = folder.appending(path: name + "-wal")
        let when = max(modified(db), modified(wal))
        if list.0 == when { return list.1 }
        // While Codex runs, its newest changes sit in a side file, which only a normal read sees.
        let live = ((try? FileManager.default.attributesOfItem(atPath: wal.path)[.size] as? Int) ?? 0) > 0
        let found = try Self.query(db, live: live, since: now.addingTimeInterval(-TurnRules.window))
        list = (when, found)
        return found
    }

    static func query(_ file: URL, live: Bool, since: Date) throws -> [Thread] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let uri = "file:\(file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file.path)?" + (live ? "mode=ro" : "immutable=1")
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { throw Failure.unreadable }
        sqlite3_busy_timeout(db, 300)
        var q: OpaquePointer?
        defer { sqlite3_finalize(q) }
        // Yours, and the ones an agent opened for you. The rest are subagents and automatic reviews.
        let sql = "SELECT id, title, preview, cwd, rollout_path FROM threads WHERE archived = 0 AND thread_source IN ('user', 'agent_created_thread') AND updated_at > ?"
        guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK else { throw Failure.unreadable }
        sqlite3_bind_int64(q, 1, Int64(since.timeIntervalSince1970))
        var out: [Thread] = []
        while true {
            switch sqlite3_step(q) {
            case SQLITE_ROW:
                func text(_ i: Int32) -> String { sqlite3_column_text(q, i).map { String(cString: $0) } ?? "" }
                out.append(Thread(id: text(0), title: text(1).isEmpty ? text(2) : text(1), cwd: text(3), file: text(4)))
            case SQLITE_DONE: return out
            default: throw Failure.unreadable
            }
        }
    }

    // MARK: The end of a thread

    /// `marked` when the start or the end of a turn was in the part that was read.
    struct End {
        var ending = Ending(), open = false, at = Date.distantPast, marked = false

        mutating func take(_ line: Data) {
            // Turns and commands are all that counts here. The rest is output, and there is much of it.
            guard Transcript.has(line, #""task_"#) || Transcript.has(line, #""turn_aborted""#) || ["adb", "metavr", "hzdb"].contains(where: { Transcript.has(line, $0) }),
                  let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let p = o["payload"] as? [String: Any] else { return }
            let time = Transcript.date(o["timestamp"])
            switch p["type"] as? String {
            case "task_started":
                self = End(open: true, at: time ?? at, marked: true)
            case "task_complete":
                open = false
                marked = true
                at = time ?? at
                ending.text = words(p)
            case "turn_aborted":
                open = false
                marked = true
                at = time ?? at
                ending.answered = true
            case "function_call", "custom_tool_call", "local_shell_call":
                if Transcript.usesDevice(String(decoding: line, as: UTF8.self)) { ending.deviceUse = time ?? ending.deviceUse }
            default: break
            }
        }
    }

    /// The end of one thread. When its file has grown, it goes on from there.
    struct Follow {
        private(set) var end = End()
        private var growing = Growing(), whole = End()

        /// Returns whether the file could be read.
        mutating func read(_ file: URL) -> Bool {
            var bytes: UInt64 = 600_000
            while true {
                var from: UInt64?, e = whole
                let rest = growing.more(file) { h, size in
                    e = End()
                    from = Growing.lineStart(h, size, last: bytes)
                    return from!
                } line: { e.take($0) }
                guard let rest else { return false }
                whole = e
                // A last line without its end can still be whole. It is read again when more has come.
                if !rest.isEmpty { e.take(rest) }
                end = e
                // One turn can write more than the part that is read first. Its start is then further back.
                guard let from, from > 0, !e.marked else { return true }
                growing = Growing()
                bytes *= 4
            }
        }
    }

    static func parse(_ lines: [Data]) -> End {
        var e = End()
        lines.forEach { e.take($0) }
        return e
    }
}
