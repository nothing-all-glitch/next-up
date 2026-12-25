import Foundation

/// The facts about one session, whichever app it runs in.
public struct SessionFacts: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case busy, waiting(String), idle, closed }
    /// The short question the Claude app stores beside a finished turn.
    public struct Box: Equatable, Sendable {
        public var ask: String?
        public var recap: String?
        public var fresh: Bool
        public init(ask: String?, recap: String?, fresh: Bool) { self.ask = ask; self.recap = recap; self.fresh = fresh }
    }
    public var status: Status
    public var box: Box?
    public var ending: Ending?
    public var archived: Bool
    public var lastActivity: Date
    public init(status: Status, box: Box? = nil, ending: Ending? = nil, archived: Bool = false, lastActivity: Date) {
        self.status = status; self.box = box; self.ending = ending; self.archived = archived; self.lastActivity = lastActivity
    }
}

/// What the end of a transcript says.
public struct Ending: Equatable, Sendable {
    public var text = ""
    /// When the agent last said or asked something.
    public var at: Date?
    /// A question card that nobody answered.
    public var card: String?
    public var cardCount = 0
    /// You wrote something after the agent's last words.
    public var answered = false
    /// The step the agent is on, from its own task list.
    public var step: String?
    /// Changes to a task list that was written further back than was read.
    public var loose = 0
    /// A message of the agent, or words of yours, was in the part that was read.
    var met = false
    /// When it last wrote anything at all, a command and its result included.
    public var wrote: Date?
    /// When it last sent a command to the headset or the phone.
    public var deviceUse: Date?
    public init() {}
}

public enum Verdict: Equatable, Sendable {
    case working
    case yours(ask: String, detail: String)
    case quiet
}

public enum TurnRules {
    /// Anything quiet for longer than this has been left behind.
    public static let window: TimeInterval = 7 * 24 * 3600

    public static func judge(_ f: SessionFacts, now: Date) -> Verdict {
        if f.archived { return .quiet }
        switch f.status {
        case .busy:
            return .working
        case .waiting(let why):
            if let card = f.ending?.card { return .yours(ask: Words.clip(card), detail: cards(f.ending)) }
            let input = why.localizedCaseInsensitiveContains("input")
            return .yours(ask: input ? "Needs your input" : "Needs your permission", detail: "")
        case .idle, .closed:
            break
        }
        if now.timeIntervalSince(f.lastActivity) > window { return .quiet }
        if f.ending?.answered == true { return .quiet }
        if let card = f.ending?.card { return .yours(ask: Words.clip(card), detail: cards(f.ending)) }
        if let box = f.box, box.fresh {
            guard let ask = box.ask, !ask.isEmpty else { return .quiet }
            return .yours(ask: Words.clip(ask), detail: box.recap ?? "")
        }
        if let text = f.ending?.text, let ask = Words.closingQuestion(text) { return .yours(ask: Words.clip(ask), detail: "") }
        return .quiet
    }

    private static func cards(_ e: Ending?) -> String {
        guard let n = e?.cardCount, n > 1 else { return "" }
        return "It has \(n) questions."
    }
}

public enum Words {
    // Swift builds a pattern again each time its line runs, which takes longer than using it. So each is built once.
    nonisolated(unsafe) private static let greeting = /(?i)what.s on your mind|(how|what) can i (help|do for)|what would you like to (do|work on)/
    nonisolated(unsafe) private static let link = /\[([^\]]*)\]\([^)]*\)/
    nonisolated(unsafe) private static let bullet = /\s*(?:[-*+]|\d+[.)])\s+/
    nonisolated(unsafe) private static let quote = /\s*>+\s*/

    /// The last sentence, when the message closes by asking something.
    public static func closingQuestion(_ text: String) -> String? {
        guard let last = text.split(whereSeparator: \.isNewline).last(where: { !$0.allSatisfy(\.isWhitespace) }) else { return nil }
        let line = plain(String(last))
        guard line.hasSuffix("?") else { return nil }
        var start = line.startIndex
        var i = line.startIndex
        while i < line.endIndex {
            let next = line.index(after: i)
            if ".!?:".contains(line[i]), next < line.endIndex, line[next] == " " {
                let after = line.index(after: next)
                if after < line.endIndex, line[after].isUppercase { start = after }
            }
            i = next
        }
        let ask = String(line[start...])
        // A greeting asks for work. It isn't stuck without an answer.
        if ask.contains(greeting) { return nil }
        return ask.count > 3 ? ask : nil
    }

    /// Removes the Markdown an agent writes, keeping the words.
    public static func plain(_ s: String) -> String {
        var t = s
        if t.contains("](") { t = t.replacing(link) { String($0.1) } }
        if let m = t.prefixMatch(of: bullet) { t.removeSubrange(m.range) }
        if let m = t.prefixMatch(of: quote) { t.removeSubrange(m.range) }
        for mark in ["**", "`", "__"] where t.contains(mark) { t = t.replacing(mark, with: "") }
        t = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "*_")))
    }

    /// Shortens at a word, so two lines of the panel always hold it.
    public static func clip(_ s: String, _ max: Int = 110) -> String {
        let t = plain(s)
        guard t.count > max else { return t }
        let cut = t.prefix(max - 1)
        let end = cut.lastIndex(of: " ") ?? cut.endIndex
        return cut[..<end].trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.")) + "…"
    }

    /// "paper-boats-vr" becomes "Paper Boats VR". Names already written with capitals stay.
    public static func projectName(_ folder: String) -> String {
        folder.split(whereSeparator: { "-_ ".contains($0) }).map { w in
            let s = String(w)
            if ["vr", "ui", "ai", "tv"].contains(s.lowercased()) { return s.uppercased() }
            return s == s.lowercased() ? s.prefix(1).uppercased() + s.dropFirst() : s
        }.joined(separator: " ")
    }
}
