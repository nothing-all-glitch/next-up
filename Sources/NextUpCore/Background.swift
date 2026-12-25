import Foundation

/// What still goes on in a session after its agent has ended its turn. Claude calls such a session idle.
public enum Background: Equatable, Sendable {
    case helpers(Int), commands(Int)

    /// For the agents' side.
    var words: String {
        switch self {
        case .helpers(let n): n == 1 ? "1 helper working" : "\(n) helpers working"
        case .commands(let n): n == 1 ? "Command running" : "\(n) commands running"
        }
    }
    /// For beside a question of yours.
    var aside: String {
        switch self {
        case .helpers(let n): n == 1 ? "A helper is still working." : "\(n) helpers are still working."
        case .commands(let n): n == 1 ? "A command is still running." : "\(n) commands are still running."
        }
    }
}

/// An agent that another one started.
struct Helper: Equatable {
    var task: String, started: Date

    /// Every helper has two files: what it says, and a small one that says when it has finished.
    static func files(beside transcript: URL) -> [(says: URL, facts: URL)] {
        let folder = transcript.deletingPathExtension().appending(path: "subagents")
        return (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) ?? .init()).compactMap { $0 as? URL }
            .filter { $0.pathExtension == "jsonl" }.map { ($0, $0.deletingPathExtension().appendingPathExtension("meta.json")) }
    }

    /// The ones that haven't finished. One that was cut off never says so, but it also stops writing.
    static func running(beside transcript: URL, since start: Date, now: Date) -> [Helper] {
        files(beside: transcript).compactMap { f in
            let wrote = modified(f.says)
            guard wrote > start, now.timeIntervalSince(wrote) < Quiet.limit, let facts = json(f.facts), facts["finished"] as? Bool != true else { return nil }
            return Helper(task: facts["description"] as? String ?? "", started: created(f.says))
        }
    }
}

extension Processes {
    struct Command: Equatable { var task: String, started: Date }

    /// The commands that a session has running. Claude lets each one write to a file that is named after its task.
    static func commands(of pid: Int32) -> [Command] {
        var children = [pid_t](repeating: 0, count: 1024)
        let n = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.size))
        return children.prefix(Int(max(0, n))).compactMap { child in
            var out = vnode_fdinfowithpath(), info = proc_bsdinfo()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size), infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidfdinfo(child, 1, PROC_PIDFDVNODEPATHINFO, &out, size) == size, proc_pidinfo(child, PROC_PIDTBSDINFO, 0, &info, infoSize) == infoSize else { return nil }
            let file = URL(filePath: withUnsafeBytes(of: out.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) })
            guard file.pathExtension == "output", file.deletingLastPathComponent().lastPathComponent == "tasks" else { return nil }
            return Command(task: file.deletingPathExtension().lastPathComponent, started: Date(timeIntervalSince1970: Double(info.pbi_start_tvsec)))
        }
    }
}

/// When the commands of a session ran on their own, from what it noted.
struct CommandLog {
    private(set) var past: [Stretch] = []
    private var open: [String: Date] = [:]

    mutating func note(_ line: Data) {
        let starts = Transcript.has(line, #""backgroundTaskId":""#)
        guard starts || (!open.isEmpty && Transcript.has(line, "<task-id>")),
              let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let at = Transcript.date(o["timestamp"]) else { return }
        if starts, let id = (o["toolUseResult"] as? [String: Any])?["backgroundTaskId"] as? String { open[id] = at; return }
        for (id, from) in open where line.range(of: Data("<task-id>\(id)</task-id>".utf8)) != nil {
            past.append(Stretch(.command, from, at))
            open[id] = nil
        }
    }
}
