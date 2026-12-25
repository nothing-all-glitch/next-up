import Foundation
import Testing
@testable import NextUpCore

/// A home folder with one live session in it.
private struct Home {
    let url = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)")
    let now = Date()
    var project: URL { url.appending(path: ".claude/projects/-u-Dev-orbit") }
    var helpers: URL { project.appending(path: "c1/subagents") }

    init(status: String = "idle", closing: String = "I’ll report when it’s done.") throws {
        let records = url.appending(path: "Library/Application Support/Claude/claude-code-sessions/a/b"), live = url.appending(path: ".claude/sessions")
        for f in [records, live, helpers] { try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        try #"{"sessionId":"local_1","cliSessionId":"c1","title":"Valley","cwd":"/u/Dev/orbit","lastActivityAt":\#(ms(0))}"#.write(to: records.appending(path: "local_1.json"), atomically: true, encoding: .utf8)
        try #"{"hostSessionId":"local_1","pid":7,"status":"\#(status)","startedAt":\#(ms(300)),"statusUpdatedAt":\#(ms(5))}"#.write(to: live.appending(path: "1.json"), atomically: true, encoding: .utf8)
        try transcript([#""type":"assistant","timestamp":"\#(stamp(5))","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"\#(closing)"}]}"#])
    }
    func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
    func ms(_ m: Double) -> Int { Int(ago(m).timeIntervalSince1970 * 1000) }
    func stamp(_ m: Double) -> String { ago(m).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    func transcript(_ lines: [String]) throws { try (lines.map { "{\($0)}" }.joined(separator: "\n") + "\n").write(to: project.appending(path: "c1.jsonl"), atomically: true, encoding: .utf8) }
    func helper(_ id: String, wrote: [Double], finished: Bool = false, task: String = "Review the valley") throws {
        let says = helpers.appending(path: "agent-\(id).jsonl")
        try wrote.map { #"{"type":"assistant","isSidechain":true,"timestamp":"\#(stamp($0))","message":{"content":[]}}"# + "\n" }.joined().write(to: says, atomically: true, encoding: .utf8)
        try #"{"description":"\#(task)"\#(finished ? #","finished":true"# : "")}"#.write(to: helpers.appending(path: "agent-\(id).meta.json"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: ago(wrote.last!), .creationDate: ago(wrote.first!)], ofItemAtPath: says.path)
    }
    func read(alive: Bool = true, _ commands: [Processes.Command] = []) throws -> Reading {
        try ClaudeSessions(home: url, alive: { _, _ in alive }, commands: { $0 == 7 ? commands : [] }).read(names: Names(root: "/u/Dev"), now: now)
    }
    func done() { try? FileManager.default.removeItem(at: url) }
}

@Suite("On somebody else’s Mac") struct NewMac {
    @Test func whatIsMissingIsNotAlwaysWrong() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)"), fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        func add(_ f: String) throws { try fm.createDirectory(at: home.appending(path: f), withIntermediateDirectories: true) }
        func problem() async -> String? { await SessionReader(home: home, names: Names(root: "/u")).read().problem }
        try add("Desktop")
        #expect(await problem() == "Can’t find Claude or Codex sessions on this Mac")
        try add(".codex")
        #expect(await problem() == nil)
        // Claude was used, so a missing list is a problem.
        try add(".claude")
        #expect(await problem() == "Can’t read Claude sessions")
        try add(".claude/sessions"); try add("Library/Application Support/Claude/claude-code-sessions")
        #expect(await problem() == nil)
    }
    @Test func projectsCanBeAnywhere() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)"), fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let free = Names.standard(home: home, chosen: nil, own: [:]), chosen = Names.standard(home: home, chosen: home.path + "/Code", own: [:])
        #expect(free.project(cwd: home.path + "/Code/paper-boats", title: "t") == "Paper Boats" && free.project(cwd: home.path, title: "t") == "t")
        #expect(await NotesReader(names: free).read() == Reading())
        #expect(chosen.root == home.path + "/Code")
        // You chose this folder, so you should know that it isn't there.
        #expect(await NotesReader(names: chosen).read().problem != nil)
        try fm.createDirectory(at: home.appending(path: "Desktop/Development"), withIntermediateDirectories: true)
        #expect(Names.standard(home: home, chosen: nil, own: [:]).root == home.path + "/Desktop/Development")
    }
}

@Suite("After the agent has stopped") struct BackgroundTests {
    @Test func aHelperKeepsTheSessionInTheList() throws {
        let h = try Home()
        defer { h.done() }
        #expect(try h.read() == Reading())
        try h.helper("a", wrote: [9, 1])
        let w = try #require(try h.read().working.first)
        #expect(w.background == .helpers(1) && w.doing == "1 helper working: Review the valley" && abs(w.since.timeIntervalSince(h.ago(9))) < 1 && !w.late && w.quiet == nil)
        try h.helper("b", wrote: [6, 2])
        #expect(try h.read().working.first?.doing == "2 helpers working")
        // Finished, or cut off without a word.
        try h.helper("a", wrote: [9, 1], finished: true)
        try h.helper("b", wrote: [40, 13])
        #expect(try h.read() == Reading())
        // Once Claude is closed, nothing of it runs.
        try h.helper("a", wrote: [9, 1])
        #expect(try h.read(alive: false) == Reading())
    }

    @Test func aCommandKeepsItToo() throws {
        let h = try Home()
        defer { h.done() }
        let short = Processes.Command(task: "b1", started: h.ago(23)), long = Processes.Command(task: "b2", started: h.ago(130))
        let w = try #require(try h.read([short]).working.first)
        #expect(w.background == .commands(1) && w.doing == "Command running" && w.since == h.ago(23) && !w.late)
        let two = try #require(try h.read([short, long]).working.first)
        #expect(two.doing == "2 commands running" && two.since == h.ago(130) && two.late)
        // A helper says more than the command it runs.
        try h.helper("a", wrote: [9, 1])
        #expect(try h.read([short]).working.first?.background == .helpers(1))
    }

    @Test func aQuestionStaysYours() throws {
        let h = try Home(closing: "Built. Shall I go on?")
        defer { h.done() }
        let r = try h.read([.init(task: "b1", started: h.ago(3))])
        #expect(r.working.isEmpty && r.items.first?.detail == "Asked in “Valley”. A command is still running.")
        #expect(try h.read().items.first?.detail == "Asked in “Valley”.")
        #expect(try h.read().items.first?.id == r.items.first?.id)
    }

    @Test func aBusyAgentSpeaksForItself() throws {
        let h = try Home(status: "busy")
        defer { h.done() }
        try h.helper("a", wrote: [9, 1])
        let w = try h.read([.init(task: "b1", started: h.ago(3))]).working
        #expect(w.count == 1 && w[0].background == nil)
    }

    @Test func whatNeverEndsGoesLast() {
        func agent(_ id: String, _ m: Double, late: Bool = false) -> WorkingAgent {
            var a = WorkingAgent(session: id, project: "", doing: "", since: now.addingTimeInterval(-m * 60), opens: nil)
            a.late = late
            return a
        }
        #expect(Snapshot([Reading(working: [agent("server", 600, late: true), agent("new", 2), agent("old", 90)])]).working.map(\.id) == ["old", "new", "server"])
    }

    @Test func findsTheCommandsOfAProcess() throws {
        let tasks = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)/tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tasks.deletingLastPathComponent()) }
        func start(_ file: String) throws -> Process {
            let f = tasks.appending(path: file)
            FileManager.default.createFile(atPath: f.path, contents: nil)
            let p = Process()
            p.executableURL = URL(filePath: "/bin/sleep")
            p.arguments = ["20"]
            p.standardOutput = try FileHandle(forWritingTo: f)
            try p.run()
            return p
        }
        let command = try start("b1x.output"), other = try start("notes.txt")
        let me = ProcessInfo.processInfo.processIdentifier
        let found = Processes.commands(of: me)
        #expect(found.map(\.task) == ["b1x"] && abs(found[0].started.timeIntervalSinceNow) < 5)
        for p in [command, other] { p.terminate(); p.waitUntilExit() }
        #expect(Processes.commands(of: me).isEmpty)
    }

    @Test func whatACommandIsFor() throws {
        let h = try Home()
        defer { h.done() }
        try h.transcript([#""type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"make","description":"Build the valley"}}]}"#,
                          #""type":"user","toolUseResult":{"backgroundTaskId":"b1"},"message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}"#,
                          #""type":"copy","text":"\"id\":\"t1\" and \"backgroundTaskId\":\"b1\"""#])
        #expect(Transcript.purpose(of: "b1", in: h.project.appending(path: "c1.jsonl")) == "Build the valley")
        #expect(Transcript.purpose(of: "b2", in: h.project.appending(path: "c1.jsonl")) == nil)
        // The app can look before the note is there.
        let app = ClaudeSessions(home: h.url, alive: { _, _ in true }, commands: { _ in [.init(task: "b1", started: h.ago(3))] })
        func doing() throws -> String? { try app.read(names: Names(root: "/u/Dev"), now: h.now).working.first?.doing }
        let whole = try String(contentsOf: h.project.appending(path: "c1.jsonl"), encoding: .utf8)
        try h.transcript([#""type":"assistant","message":{"content":[]}"#])
        #expect(try doing() == "Command running")
        try whole.write(to: h.project.appending(path: "c1.jsonl"), atomically: true, encoding: .utf8)
        #expect(try doing() == "Command running: Build the valley")
    }
}

@Suite("Today, after the agent has stopped") struct BackgroundDay {
    private let zero = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10))!
    private func at(_ m: Double) -> Date { zero.addingTimeInterval(m * 60) }
    private func kinds(_ s: [Stretch]) -> [String] { s.map { "\($0.kind) \(Int($0.from.timeIntervalSince(zero) / 60))-\(Int($0.to.timeIntervalSince(zero) / 60))" } }

    @Test func fillsOnlyWhatIsEmpty() {
        let own = [Stretch(.work, at(0), at(10)), Stretch(.quiet, at(10), at(30)), Stretch(.work, at(30), at(40)), Stretch(.wait, at(60), at(90))]
        let helpers = [Stretch(.work, at(5), at(20)), Stretch(.work, at(8), at(15)), Stretch(.work, at(55), at(70))]
        #expect(kinds(Diary.layer(own, helpers: helpers, commands: [Stretch(.command, at(35), at(100))], since: at(0)))
            == ["work 0-20", "quiet 20-30", "work 30-40", "command 40-55", "work 55-60", "wait 60-90", "command 90-100"])
        #expect(Diary.layer(own, helpers: [], commands: [], since: at(0)) == own)
    }

    @Test func theLogOfACommand() {
        func stamp(_ m: Double) -> String { at(m).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
        var log = CommandLog()
        log.note(Data(#"{"type":"user","timestamp":"\#(stamp(5))","toolUseResult":{"backgroundTaskId":"b1"}}"#.utf8))
        log.note(Data(#"{"type":"queue-operation","timestamp":"\#(stamp(7))","content":"<task-id>b2</task-id>"}"#.utf8))
        #expect(log.past.isEmpty)
        // The end is told more than once.
        for m in [9.0, 11] { log.note(Data(#"{"type":"queue-operation","timestamp":"\#(stamp(m))","content":"<task-id>b1</task-id>"}"#.utf8)) }
        #expect(kinds(log.past) == ["command 5-9"])
    }

    @Test func theLiveListGoesOn() {
        func lane(_ id: String) -> Lane { Lane(session: id, project: id, title: id, opens: nil, past: [Stretch(.work, at(0), at(10))]) }
        var s = Snapshot()
        s.working = [("helped", Background.helpers(1), false), ("runs", .commands(1), true)].map { id, b, late in
            var a = WorkingAgent(session: id, project: id, doing: "", since: at(8), opens: nil)
            a.background = b; a.late = late
            return a
        }
        let l = Day.lanes([lane("runs"), lane("helped"), lane("over")], s, now: at(200))
        #expect(l.map(\.id) == ["helped", "over", "runs"])
        #expect(kinds(l[0].past) == ["work 0-200"] && l[0].state == .background(.helpers(1), at(8)))
        #expect(kinds(l[2].past) == ["work 0-10", "command 10-200"] && l[2].total(.work) == 600)
        #expect(Day.sentence(l, at: at(100)) == "1 working")
        // A command alone doesn't keep empty hours from being folded.
        #expect(DayScale([l[2]], now: at(200), width: 400).pieces.contains { $0.folded })
    }

    @Test func aHelpersOwnFileTellsWhenItWorked() async throws {
        let h = try Home()
        defer { h.done() }
        // Tests can run just after four, when the day is only minutes old.
        guard h.ago(30) > Day.start(h.now) else { return }
        try h.transcript([#""type":"user","timestamp":"\#(h.stamp(25))","message":{"content":"go"}"#, #""type":"assistant","timestamp":"\#(h.stamp(20))","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Started."}]}"#])
        try h.helper("a", wrote: [21, 15, 8], finished: true)
        let lane = try #require(await DayReader(home: h.url, names: Names(root: "/u/Dev")).read(now: h.now).first)
        #expect(abs(lane.total(.work) - 300) < 1 && lane.helpers.count == 1)
        let shown = try #require(Day.lanes([lane], Snapshot(), now: h.now).first)
        #expect(shown.past.count == 1 && abs(shown.total(.work) - 17 * 60) < 2)
    }
}
