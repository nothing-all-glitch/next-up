import Foundation

/// Reads only the end of a Claude Code transcript. Whole files reach hundreds of megabytes.
public enum Transcript {
    static func ending(of url: URL) -> Ending? {
        var f = Follow()
        return f.read(url)
    }

    /// What the end of one transcript says. When the file has grown, it goes on from there.
    struct Follow {
        private(set) var ending = Ending()
        private var growing = Growing(), page = Page()
        /// Only the last words were read. That is enough for an agent that has stopped.
        private var short = false
        /// How far the task list had moved on when its beginning was last searched for.
        private var searched: Int?

        /// `deep` also finds the step that a busy agent is on.
        mutating func read(_ url: URL, deep: Bool = false) -> Ending? {
            if deep, short { growing = Growing(); short = false }
            var bytes: UInt64 = deep ? 400_000 : 64_000
            while true {
                var from: UInt64?, p = page
                let rest = growing.more(url) { h, size in
                    p = Page()
                    from = Growing.lineStart(h, size, last: bytes)
                    return from!
                } line: { p.take($0) }
                guard let rest else { return nil }
                page = p
                // A last line without its end can still be whole. It is read again when more has come.
                if !rest.isEmpty { p.take(rest) }
                var e = p.result
                // Tool output, or records that aren't messages, can fill the whole part. The agent's words are then further back.
                if let from, from > 0, bytes < 400_000 ? e.text.isEmpty && e.card == nil : !e.met {
                    growing = Growing()
                    bytes = max(400_000, bytes * 4)
                    continue
                }
                if let from { short = from > 0 && bytes < 400_000; searched = nil }
                if deep, page.steps.isEmpty, searched != e.loose {
                    searched = e.loose
                    page.steps = Transcript.steps(in: url)
                    e = page.steps.isEmpty ? e : page.result
                }
                e.step = e.step ?? ending.step
                e.deviceUse = e.deviceUse ?? ending.deviceUse
                ending = e
                return e
            }
        }
    }

    /// Finds the agent's last whole task list, however far back it is, and the changes since. Only those lines are read
    /// closely, and the file is mapped, not loaded.
    static func steps(in url: URL) -> [Step] {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return [] }
        let mark = Data("__update_plan\"".utf8), whole = Data("\"items\"".utf8), newline = Data([0x0A])
        var lines: [Data] = [], end = data.endIndex, page = Page()
        let limit = max(data.startIndex, data.endIndex - 200_000_000)
        while end > limit, let hit = data.range(of: mark, options: .backwards, in: limit..<end) {
            let from = data.range(of: newline, options: .backwards, in: limit..<hit.lowerBound)?.upperBound ?? limit
            let to = data.range(of: newline, in: hit.upperBound..<data.endIndex)?.lowerBound ?? data.endIndex
            let line = data[from..<to]
            end = from
            // Other kinds of records repeat these lines, and tool output can quote them.
            guard line.count < 100_000, let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  o["type"] as? String == "assistant", o["isSidechain"] as? Bool != true else { continue }
            lines.append(line)
            if line.range(of: whole) != nil { break }
        }
        lines.reversed().forEach { page.take($0) }
        return page.steps
    }

    /// What the agent said a command was for, given the task that it became.
    static func purpose(of task: String, in url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        let newline = Data([0x0A]), limit = max(data.startIndex, data.endIndex - 200_000_000)
        /// The last record with these words that has what is asked for.
        func last<T>(_ words: String, before end: Int, _ pick: ([String: Any]) -> T?) -> (T, Int)? {
            var end = end
            while end > limit, let hit = data.range(of: Data(words.utf8), options: .backwards, in: limit..<end) {
                let from = data.range(of: newline, options: .backwards, in: limit..<hit.lowerBound)?.upperBound ?? limit
                let to = data.range(of: newline, in: hit.upperBound..<data.endIndex)?.lowerBound ?? data.endIndex
                if to - from < 1_000_000, let o = try? JSONSerialization.jsonObject(with: data[from..<to]) as? [String: Any], let found = pick(o) { return (found, from) }
                end = from
            }
            return nil
        }
        func blocks(_ o: [String: Any]) -> [[String: Any]] { (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] }
        guard let (call, at) = last(#""backgroundTaskId":"\#(task)""#, before: data.endIndex, { o in blocks(o).lazy.compactMap { $0["tool_use_id"] as? String }.first }) else { return nil }
        return last(#""id":"\#(call)""#, before: at) { o in
            blocks(o).first { $0["id"] as? String == call }.map { ($0["input"] as? [String: Any])?["description"] as? String ?? "" }
        }?.0
    }

    static func parse(_ lines: [Data]) -> Ending {
        var p = Page()
        lines.forEach { p.take($0) }
        return p.result
    }

    typealias Step = (words: String, status: String)

    /// Goes through the messages one by one and keeps what matters at the end.
    struct Page {
        private var e = Ending()
        var steps: [Step] = []

        var result: Ending {
            var e = e
            e.step = steps.first { $0.status == "in_progress" }?.words
            if !steps.isEmpty { e.loose = 0 }
            return e
        }

        mutating func take(_ line: Data) {
            // Most of a transcript is not messages, and finding that out is much quicker than reading the line.
            guard has(line, #""assistant""#) || has(line, #""user""#), let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  o["isSidechain"] as? Bool != true,
                  let type = o["type"] as? String, type == "assistant" || type == "user",
                  let message = o["message"] as? [String: Any] else { return }
            let blocks = message["content"] as? [[String: Any]] ?? []
            e.wrote = date(o["timestamp"]) ?? e.wrote
            if type == "assistant" {
                e.met = true
                for b in blocks {
                    switch b["type"] as? String {
                    case "text":
                        let t = (b["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { e.text = t; e.at = date(o["timestamp"]) ?? e.at; e.answered = false; e.card = nil; e.cardCount = 0 }
                    case "tool_use":
                        let input = b["input"] as? [String: Any] ?? [:]
                        let name = b["name"] as? String ?? ""
                        e.answered = false
                        e.card = nil
                        if name == "AskUserQuestion" {
                            let q = input["questions"] as? [[String: Any]] ?? []
                            e.card = q.first?["question"] as? String
                            e.cardCount = q.count
                            e.at = date(o["timestamp"]) ?? e.at
                        } else if name.hasSuffix("update_plan") {
                            advance(&steps, input)
                            if steps.isEmpty { e.loose += 1 }
                        } else if name == "Bash", let c = input["command"] as? String, usesDevice(c) {
                            e.deviceUse = date(o["timestamp"]) ?? e.deviceUse
                        }
                    default: break
                    }
                }
            } else if o["isMeta"] as? Bool != true {
                if let results = blocks.first(where: { $0["type"] as? String == "tool_result" }) {
                    // A dismissed card still leaves the agent stopped. A real answer doesn't.
                    if e.card != nil, !String(describing: results["content"] ?? "").contains("doesn't want to proceed") { e.card = nil }
                    return
                }
                let said = (message["content"] as? String) ?? blocks.compactMap { $0["text"] as? String }.joined(separator: " ")
                let t = said.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty, !t.hasPrefix("[Request interrupted") { e.answered = true; e.card = nil; e.met = true }
            }
        }
    }

    static func has(_ line: Data, _ words: StaticString) -> Bool {
        line.withUnsafeBytes { b in b.baseAddress.map { memmem($0, b.count, words.utf8Start, words.utf8CodeUnitCount) != nil } ?? false }
    }

    /// What one line says about the session's day.
    static func beat(_ line: Data) -> (Diary.Beat, Date)? {
        guard has(line, #""type":"assistant""#) || has(line, #""type":"user""#),
              let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], o["isSidechain"] as? Bool != true,
              let type = o["type"] as? String, type == "assistant" || type == "user",
              let at = date(o["timestamp"]), let message = o["message"] as? [String: Any] else { return nil }
        let blocks = message["content"] as? [[String: Any]] ?? []
        if type == "assistant" {
            let tools = blocks.filter { $0["type"] as? String == "tool_use" }
            if let last = tools.last {
                let helpers = tools.filter { ["Agent", "Task", "Workflow"].contains($0["name"] as? String) }.compactMap { $0["id"] as? String }
                return (last["name"] as? String == "AskUserQuestion" ? .card : .wrote(helpers: helpers), at)
            }
            guard ["end_turn", "stop_sequence"].contains(message["stop_reason"] as? String) else { return (.wrote(), at) }
            let text = blocks.last { $0["type"] as? String == "text" }?["text"] as? String
            return (.done(asks: text.flatMap(Words.closingQuestion) != nil), at)
        }
        let results = blocks.filter { $0["type"] as? String == "tool_result" }
        if o["isMeta"] as? Bool == true || !results.isEmpty { return (.wrote(results: results.compactMap { $0["tool_use_id"] as? String }), at) }
        let said = (message["content"] as? String) ?? blocks.compactMap { $0["text"] as? String }.joined(separator: " ")
        return (said.hasPrefix("[Request interrupted") ? .cut : .prompt, at)
    }

    /// Any message of a helper. When it wrote is all that its agent's day needs.
    static func sign(_ line: Data) -> (Diary.Beat, Date)? {
        guard has(line, #""type":"assistant""#) || has(line, #""type":"user""#),
              let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let at = date(o["timestamp"]) else { return nil }
        return (.wrote(), at)
    }

    private static func advance(_ steps: inout [Step], _ input: [String: Any]) {
        if let items = input["items"] as? [[String: Any]] {
            steps = items.map { ($0["content"] as? String ?? "", $0["status"] as? String ?? "") }
            return
        }
        if input["advance"] as? Bool == true, let i = steps.firstIndex(where: { $0.status == "in_progress" }) {
            steps[i].status = "completed"
            if let n = steps[i...].firstIndex(where: { $0.status == "pending" }) { steps[n].status = "in_progress" }
        }
        for d in input["done"] as? [Int] ?? [] where steps.indices.contains(d - 1) { steps[d - 1].status = "completed" }
        if let s = input["start"] as? Int, steps.indices.contains(s - 1) { steps[s - 1].status = "in_progress" }
    }

    nonisolated(unsafe) private static let device = /\badb\b|\bmetavr\b|\bhzdb\b/
    static func usesDevice(_ command: String) -> Bool { command.contains(device) }

    private static let time = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static func date(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        return try? Date(s, strategy: time)
    }
}
