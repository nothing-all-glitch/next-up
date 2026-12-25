import Foundation
import SQLite3
import Testing
@testable import NextUpCore

let now = Date(timeIntervalSince1970: 1_800_000_000)

func facts(_ status: SessionFacts.Status = .idle, box: SessionFacts.Box? = nil, text: String? = nil, archived: Bool = false, days: Double = 0.1, change: (inout Ending) -> Void = { _ in }) -> SessionFacts {
    var e = Ending()
    e.text = text ?? ""
    change(&e)
    return SessionFacts(status: status, box: box, ending: e, archived: archived, lastActivity: now.addingTimeInterval(-days * 86400))
}

@Suite struct Turns {
    @Test func aClosingQuestionIsYourTurn() {
        #expect(TurnRules.judge(facts(text: "Tests pass.\n\nShould I commit it?"), now: now) == .yours(ask: "Should I commit it?", detail: ""))
    }
    @Test func finishedWorkIsNot() {
        #expect(TurnRules.judge(facts(text: "Which one? The second. All committed."), now: now) == .quiet)
    }
    @Test func theStoredQuestionWinsWhileItIsFresh() {
        let box = SessionFacts.Box(ask: "Start the release?", recap: "Stats checked.", fresh: true)
        #expect(TurnRules.judge(facts(.closed, box: box, text: "Long text ending in a question?"), now: now) == .yours(ask: "Start the release?", detail: "Stats checked."))
    }
    @Test func aFreshBoxWithoutAQuestionMeansFinished() {
        #expect(TurnRules.judge(facts(box: .init(ask: nil, recap: "Done.", fresh: true)), now: now) == .quiet)
    }
    @Test func anOldBoxIsIgnored() {
        #expect(TurnRules.judge(facts(box: .init(ask: "Old question?", recap: nil, fresh: false), text: "All done."), now: now) == .quiet)
    }
    @Test func aBusyAgentHasIt() {
        #expect(TurnRules.judge(facts(.busy, text: "Shall I go on?"), now: now) == .working)
    }
    @Test func permissionAndInputNeedYou() {
        #expect(TurnRules.judge(facts(.waiting("dialog open")), now: now) == .yours(ask: "Needs your permission", detail: ""))
        #expect(TurnRules.judge(facts(.waiting("input needed")), now: now) == .yours(ask: "Needs your input", detail: ""))
    }
    @Test func answeredArchivedAndOldAreQuiet() {
        #expect(TurnRules.judge(facts(text: "Go on?") { $0.answered = true }, now: now) == .quiet)
        #expect(TurnRules.judge(facts(text: "Go on?", archived: true), now: now) == .quiet)
        #expect(TurnRules.judge(facts(text: "Go on?", days: 8), now: now) == .quiet)
    }
}

@Suite struct Transcripts {
    func line(_ s: String) -> Data { Data(s.utf8) }

    @Test func aDismissedCardStillWaits() {
        let e = Transcript.parse([
            line(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Your answers will change the plan."}]}}"#),
            line(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"AskUserQuestion","input":{"questions":[{"question":"Which track?"},{"question":"When?"}]}}]}}"#),
            line(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"a","content":"The user doesn't want to proceed with this tool use."}]}}"#),
            line(#"{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#),
        ])
        #expect(e.card == "Which track?" && e.cardCount == 2 && !e.answered)
    }
    @Test func anAnsweredCardDoesNot() {
        let e = Transcript.parse([
            line(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"AskUserQuestion","input":{"questions":[{"question":"Which track?"}]}}]}}"#),
            line(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"a","content":"The blue one"}]}}"#),
        ])
        #expect(e.card == nil)
    }
    @Test func brokenLinesAndSubagentsAreSkipped() {
        let e = Transcript.parse([
            line(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Real."}]}}"#), line(#"{"type":"assis"#),
            line(#"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"Subagent?"}]}}"#),
        ])
        #expect(e.text == "Real.")
    }
    @Test func aListFarBackIsFound() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: f) }
        let list = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"x__update_plan","input":{"items":[{"content":"One","status":"in_progress"},{"content":"Two","status":"pending"}]}}]}}"#
        let next = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"x__update_plan","input":{"advance":true}}]}}"#
        let copy = list.replacing(#"{"type":"assistant""#, with: #"{"type":"copy""#)
        let noise = #"{"type":"user","message":{"content":[{"type":"tool_result","content":"\#(String(repeating: "x", count: 5000)) __update_plan"}]}}"#
        try ([list] + Array(repeating: noise, count: 200) + [copy, next, noise]).joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
        #expect(Transcript.ending(of: f)?.step == nil && Transcript.ending(of: f)?.loose == 1)
        #expect(Transcript.steps(in: f).first { $0.status == "in_progress" }?.words == "Two")
        // An open panel looks for it by itself, and then follows it.
        var end = Transcript.Follow()
        let closed = end.read(f)?.step, open = end.read(f, deep: true)?.step
        #expect(closed == nil && open == "Two")
    }
    @Test func aQuestionBehindOtherRecordsIsFound() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: f) }
        let ask = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Built. Shall I go on?"}]}}"#
        let other = #"{"type":"api-request","body":"\#(String(repeating: "x", count: 5000))"}"#
        try ([ask] + Array(repeating: other, count: 400)).joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
        #expect(Transcript.ending(of: f)?.text == "Built. Shall I go on?")
        try Array(repeating: other, count: 400).joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
        #expect(Transcript.ending(of: f)?.text == "")
    }
    @Test func theCurrentStepIsFollowed() {
        let e = Transcript.parse([
            line(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"x__update_plan","input":{"items":[{"content":"One","status":"in_progress"},{"content":"Two","status":"pending"}]}}]}}"#),
            line(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"x__update_plan","input":{"advance":true}}]}}"#),
        ])
        #expect(e.step == "Two")
    }
}

@Suite struct Wording {
    @Test func takesOnlyTheLastSentence() {
        #expect(Words.closingQuestion("Version 4.2 is ready. Want me to start 4.2 with the `Home` fix?") == "Want me to start 4.2 with the Home fix?")
        #expect(Words.closingQuestion("See [the report](a/b.md). **Shall I go on?**") == "Shall I go on?")
        #expect(Words.closingQuestion("Is it done? Yes.") == nil)
        #expect(Words.closingQuestion("Hey! What’s on your mind?") == nil)
    }
    @Test func namesProjects() {
        #expect(Words.projectName("paper-boats-vr") == "Paper Boats VR")
        #expect(Words.projectName("BookShelf") == "BookShelf")
        let n = Names(root: "/u/Dev", own: ["bread-timer": "Bread & Timer"])
        #expect(n.project(cwd: "/u/Dev", title: "Storage check") == "Storage check")
        #expect(n.project(cwd: "/u/Dev/games/Two-Moons/.claude/worktrees/x-1", title: "t") == "Two Moons")
        #expect(n.project(cwd: "/u/Dev/bread-timer", title: "t") == "Bread & Timer")
    }
    @Test func clipsAtAWord() {
        let c = Words.clip(String(repeating: "word ", count: 40), 30)
        #expect(c.count <= 30 && c.hasSuffix("word…"))
    }
}

@Suite struct Notes {
    let names = Names(root: "/u/Dev")
    func items(_ t: String, _ path: String = "/u/Dev/quest-vr/games/orbit/STATE.md") -> [TurnItem] {
        ProjectNotes.items(t, file: URL(filePath: path), names: names) { _ in now }
    }
    @Test func groupsByPlace() {
        let i = items("# State\n\n## Waiting on the owner\n\n- Pick a licence for the music.\n- Sit in the headset for a minute.\n- Wear the headset again.\n- Optional: a trailer.\n\n## Next\n\n- Not this one.\n")
        #expect(i.map(\.place) == [.mac, .headset])
        #expect(i[0].ask == "Pick a licence for the music" && i[1].detail.contains("1 more on the list"))
        #expect(i[0].project == "Orbit")
    }
    @Test func aHeadsetHeadingCoversTheList() {
        let i = items("## Waiting for the owner on the headset\n\n1. **Install and launch** the build. Pass: it opens.\n2. **Swap the cups.** By hand.\n")
        #expect(i.count == 1 && i[0].place == .headset && i[0].ask == "Install and launch")
    }
    @Test func aNoteOnOneLine() {
        for t in ["Waiting on the owner: pick a licence for it.", "- Waiting on the owner: pick a licence for it.", "- **Waiting on the owner:** pick a licence for it.", "**Waiting on the owner:** pick a licence for it."] {
            #expect(items("## Music\n\n\(t)\n").map(\.ask) == ["Pick a licence for it"])
        }
    }
    @Test func finishedHeadingsAndVetoesAreLeftOut() {
        #expect(items("## Phase 2 — done on the Mac, waiting for the owner\n\n- Something old.\n").isEmpty)
        #expect(items("## Waiting on the owner\n\n- Nothing blocking.\n- The owner may veto any row.\n").isEmpty)
    }
}

@Suite struct Files {
    @Test func aDeadProcessIsNotWorkingAndABrokenFileIsReported() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let live = home.appending(path: ".claude/sessions"), rec = home.appending(path: "Library/Application Support/Claude/claude-code-sessions/a/b")
        for d in [live, rec, home.appending(path: "Dev")] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        let at = Int(now.timeIntervalSince1970 * 1000)
        try #"{"sessionId":"local_1","cliSessionId":"c1","title":"T","cwd":"","lastActivityAt":\#(at)}"#.write(to: rec.appending(path: "local_1.json"), atomically: true, encoding: .utf8)
        try #"{"pid":1,"hostSessionId":"local_1","status":"busy","startedAt":\#(at),"statusUpdatedAt":\#(at)}"#.write(to: live.appending(path: "1.json"), atomically: true, encoding: .utf8)
        let names = Names(root: "/u/Dev")
        #expect(try ClaudeSessions(home: home, alive: { _, _ in true }).read(names: names, now: now).working.count == 1)
        #expect(try ClaudeSessions(home: home, alive: { _, _ in false }).read(names: names, now: now).working.isEmpty)
        try "{ half".write(to: rec.appending(path: "local_1.json"), atomically: true, encoding: .utf8)
        #expect(throws: ClaudeSessions.Failure.self) { try ClaudeSessions(home: home).read(names: names, now: now) }
        #expect(await SessionReader(home: home, names: names).read(now: now).problem == "Can’t read Claude sessions")
        // An update of Claude can move the folder. That isn't the same as nothing waiting.
        try FileManager.default.removeItem(at: rec.deletingLastPathComponent().deletingLastPathComponent())
        #expect(await SessionReader(home: home, names: names).read(now: now).problem == "Can’t read Claude sessions")
        #expect(await NotesReader(names: Names(root: home.appending(path: "Missing").path)).read(now: now).problem == "Can’t read your project notes")
    }
}

@Suite struct Ids {
    @Test func theSameWordsAskedAgainAreANewItem() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let live = home.appending(path: ".claude/sessions"), rec = home.appending(path: "Library/Application Support/Claude/claude-code-sessions/a/b"), project = home.appending(path: ".claude/projects/-u")
        for d in [live, rec, project] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        func ms(_ s: Double) -> Int { Int((now.timeIntervalSince1970 + s) * 1000) }
        func id(_ status: String?, changed: Double = 0, card: Double? = nil) throws -> String? {
            try #"{"sessionId":"local_1","cliSessionId":"c1","title":"T","cwd":"/u","lastActivityAt":\#(ms(0))}"#.write(to: rec.appending(path: "local_1.json"), atomically: true, encoding: .utf8)
            try #"{"pid":1,"hostSessionId":"local_1","status":"\#(status ?? "idle")","waitingFor":"dialog open","startedAt":\#(ms(-900)),"statusUpdatedAt":\#(ms(changed))}"#.write(to: live.appending(path: "1.json"), atomically: true, encoding: .utf8)
            let at = now.addingTimeInterval(card ?? -600).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            let block = card == nil ? #"{"type":"text","text":"Working on it."}"# : #"{"type":"tool_use","name":"AskUserQuestion","input":{"questions":[{"question":"Which one?"}]}}"#
            try #"{"type":"assistant","timestamp":"\#(at)","message":{"content":[\#(block)]}}"#.write(to: project.appending(path: "c1.jsonl"), atomically: true, encoding: .utf8)
            return try ClaudeSessions(home: home, alive: { _, _ in status != nil }).read(names: Names(root: "/u/Dev"), now: now).items.first?.id
        }
        // Two permissions are two items. One that still waits stays the same.
        let first = try #require(try id("waiting", changed: -100))
        #expect(try id("waiting", changed: -100) == first)
        #expect(try id("waiting", changed: -50) != first)
        // A question stays the same when Claude is closed or opened again, until it is asked anew.
        let asked = try #require(try id("waiting", changed: -100, card: -200))
        #expect(try id("waiting", changed: -50, card: -200) == asked && id(nil, card: -200) == asked)
        #expect(try id("waiting", changed: -10, card: -20) != asked)
    }
}

@Suite struct Tomorrow {
    @Test func morningIsNeverTooSoon() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Karachi")!
        func at(_ d: Int, _ h: Int) -> Date { c.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
        #expect(Store.morning(after: at(25, 2), calendar: c) == at(25, 9))
        #expect(Store.morning(after: at(25, 5), calendar: c) == at(26, 9))
        #expect(Store.morning(after: at(25, 20), calendar: c) == at(26, 9))
    }
    @Test func putOffUndoAndReload() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: f) }
        var s = Store(folder: f)
        try s.putOff("a", now: now); try s.putOff("b", now: now)
        #expect(Store(folder: f).hidden(now: now) == ["a", "b"])
        #expect(try s.undo() == "b")
        #expect(Store(folder: f).hidden(now: now) == ["a"])
        #expect(s.hidden(now: now.addingTimeInterval(3 * 86400)).isEmpty)
    }
}

@Suite struct WhereItLives {
    @Test func theLessonEndsWhenYouFindTheTab() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: f) }
        var s = Store(folder: f)
        // A click on the tab before the first lesson doesn't skip it.
        try s.foundTab()
        #expect(s.lesson.isOn)
        try s.taught()
        #expect(Store(folder: f).lesson.isOn)
        try s.foundTab()
        #expect(!s.lesson.isOn && !Store(folder: f).lesson.isOn)
    }
    @Test func threeTimesAtMost() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: f) }
        var s = Store(folder: f)
        for n in 1...3 { #expect(s.lesson.isOn); try s.taught(); #expect(s.lesson.shown == n) }
        #expect(!s.lesson.isOn)
        // The items moved to tomorrow are kept apart from it.
        #expect(s.later.isEmpty && !FileManager.default.fileExists(atPath: f.appending(path: "tomorrow.json").path))
    }
}

@Suite struct Clock {
    @Test func writesTimesPlainly() {
        func ago(_ m: Double) -> String { Times.ago(now.addingTimeInterval(-m * 60), now) }
        #expect([ago(0.5), ago(12), ago(95), ago(1430), ago(1500), ago(40000)] == ["now", "12 min", "2 h", "24 h", "1 day", "27 days"])
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Karachi")!
        let noon = c.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
        #expect(Times.at(noon.addingTimeInterval(-3600 * 15), noon, calendar: c) == "21:00")
        #expect(Times.at(noon.addingTimeInterval(-86400 * 27), noon, calendar: c) == "28 Nov")
    }
}

@Suite struct Motion {
    @Test func theEdgeBendsTheWayItIsPushedAndSettles() {
        let k = [Elastic.Kick(at: now, speed: 480)]
        func bend(_ t: Double) -> Double { Elastic.bend(k, at: now.addingTimeInterval(t)) }
        #expect(bend(0) == 0 && bend(-1) == 0)
        #expect(bend(0.07) > 12 && bend(0.07) < 20)
        #expect(bend(0.24) < 0)
        #expect(abs(bend(0.94)) < 0.1 && bend(1) == 0)
    }
    @Test func aRowMeetsTheEdgeOnItsWay() throws {
        // The first of six rows leaves for the agents' side.
        let down = try #require(Elastic.meeting(row: .init(top: 4, height: 150), to: .init(top: 420, height: 19), edge: 500, to: 380))
        #expect(down > 0.05 && down < 0.4)
        // The last row is already touching it.
        #expect(Elastic.meeting(row: .init(top: 440, height: 60), to: .init(top: 480, height: 19), edge: 504, to: 440) == 0)
        let up = try #require(Elastic.meeting(row: .init(top: 560, height: 19), to: .init(top: 4, height: 62), edge: 500, to: 562))
        #expect(up > 0 && up < 0.2)
        #expect(Elastic.meeting(row: .init(top: 4, height: 60), to: .init(top: 64, height: 60), edge: 500, to: 500) == nil)
    }
}

@Suite struct Codex {
    func line(_ s: String) -> Data { Data(s.utf8) }
    @Test func readsHowATurnEnded() {
        let start = line(#"{"timestamp":"2026-12-22T10:00:00.000Z","type":"event_msg","payload":{"type":"task_started"}}"#)
        let end = line(#"{"timestamp":"2026-12-22T10:05:00.000Z","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"Done.\n\nShall I merge it?\n\n::created-thread{threadId=\"x\"}\n"}}"#)
        let stop = line(#"{"timestamp":"2026-12-22T10:05:00.000Z","type":"event_msg","payload":{"type":"turn_aborted"}}"#)
        #expect(CodexReader.parse([start]).open)
        let e = CodexReader.parse([start, end])
        #expect(!e.open && Words.closingQuestion(e.ending.text) == "Shall I merge it?")
        #expect(CodexReader.parse([start, stop]).ending.answered)
        #expect(!CodexReader.parse([start, end, start]).ending.text.contains("merge"))
    }
    @Test func aTurnLongerThanWhatIsReadFirst() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: f) }
        let start = #"{"timestamp":"2026-12-22T10:00:00.000Z","type":"event_msg","payload":{"type":"task_started"}}"#
        let end = #"{"timestamp":"2026-12-22T10:05:00.000Z","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"Done."}}"#
        let output = Array(repeating: #"{"timestamp":"2026-12-22T10:01:00.000Z","type":"response_item","payload":{"type":"function_call_output","output":"\#(String(repeating: "x", count: 5000))"}}"#, count: 200)
        func text(_ lines: [String]) -> String { lines.map { $0 + "\n" }.joined() }
        func read(_ lines: [String]) throws -> CodexReader.End {
            var all = CodexReader.Follow()
            try text(lines).write(to: f, atomically: true, encoding: .utf8)
            let ok = all.read(f)
            #expect(ok)
            return all.end
        }
        func add(_ s: String) throws {
            let h = try FileHandle(forWritingTo: f)
            try h.seekToEnd()
            try h.write(contentsOf: Data(s.utf8))
            try h.close()
        }
        let long = try read([start] + output)
        #expect(long.open && long.at == Transcript.date("2026-12-22T10:00:00.000Z"))
        // The next reading goes on from this one, and still sees the turn end.
        var one = CodexReader.Follow()
        func next() -> CodexReader.End { _ = one.read(f); return one.end }
        #expect(next().open)
        try add(text(output))
        let more = next()
        #expect(more.open && more.at == long.at)
        try add(end)
        let ended = next()
        #expect(!ended.open && ended.ending.text == "Done.")
        // After a finished turn, a long new one is found too.
        try add("\n" + text([start] + output))
        let later = next()
        #expect(later.open && later.ending.text.isEmpty)
        #expect(try !read(output).open)
        // The same reader notices that the file is another one now.
        #expect(!next().open)
    }
    @Test func noCodexIsNotAProblem() async {
        let r = await CodexReader(home: URL(filePath: "/nowhere"), names: Names(root: "/u/Dev"), running: { false }).read(now: now)
        #expect(r == Reading())
    }
    @Test func aWholeCodexFolder() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)"), codex = home.appending(path: ".codex")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        let at = Date(), stamp = at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        func rollout(_ name: String, _ lines: [String]) throws -> String {
            let f = codex.appending(path: name)
            try lines.map { #"{"timestamp":"\#(stamp)","type":"event_msg","payload":\#($0)}"# }.joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
            return f.path
        }
        let asks = try rollout("asks.jsonl", [#"{"type":"task_started"}"#, #"{"type":"task_complete","last_agent_message":"Built. Should I merge it?"}"#])
        let works = try rollout("works.jsonl", [#"{"type":"task_started"}"#])
        var db: OpaquePointer?
        sqlite3_open(codex.appending(path: "state_5.sqlite").path, &db)
        let now = Int(at.timeIntervalSince1970)
        let sql = "CREATE TABLE threads (id, title, preview, cwd, rollout_path, archived, thread_source, updated_at);"
            + "INSERT INTO threads VALUES ('a1', 'polish my idea', '', '/u/Dev/orbit', '\(asks)', 0, 'user', \(now)), ('b2', '', 'fix the valley', '/u/Dev/moon-vr', '\(works)', 0, 'user', \(now)),"
            + "('c3', 'a subagent', '', '/u/Dev/orbit', '\(asks)', 0, 'subagent', \(now)), ('d4', 'put away', '', '/u/Dev/orbit', '\(asks)', 1, 'user', \(now));"
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let r = await CodexReader(home: home, names: Names(root: "/u/Dev"), running: { true }).read(now: at)
        #expect(r.problem == nil && r.items.count == 1 && r.working.count == 1)
        #expect(r.items.first?.ask == "Should I merge it?" && r.items.first?.maker == .codex && r.items.first?.project == "Orbit")
        #expect(r.items.first?.opens?.absoluteString == "codex://threads/a1")
        #expect(r.working.first?.maker == .codex && r.working.first?.doing == "fix the valley" && r.working.first?.project == "Moon VR")
        // A time it can't read must not hide the question.
        try String(contentsOfFile: asks, encoding: .utf8).replacing(stamp, with: "soon").write(toFile: asks, atomically: true, encoding: .utf8)
        #expect(await CodexReader(home: home, names: Names(root: "/u/Dev"), running: { true }).read(now: Date()).items.count == 1)
        // Quit halfway, the open turn is nobody's.
        #expect(await CodexReader(home: home, names: Names(root: "/u/Dev"), running: { false }).read(now: at).working.isEmpty)
    }
    @Test func namesItsWorktrees() {
        #expect(Names(root: "/u/Dev").project(cwd: "/u/.codex/worktrees/pb-art/paper-boats-vr", title: "t") == "Paper Boats VR")
    }
}

@Suite struct Connected {
    let quest = "2G0Y         device usb:2-1 product:eureka model:Quest_3 device:eureka transport_id:1\n10.0.0.5:5555 device product:eureka model:Quest_3 device:eureka transport_id:2\n"
    @Test func oneHeadsetListedTwiceIsOne() {
        let d = DeviceReader.parse(quest, names: [:])
        #expect(d == [Device(name: "Quest 3", place: .headset, link: .cable, ready: true)])
        #expect(DeviceReader.parse(String(quest.split(separator: "\n")[1]), names: [:]).first?.link == .wifi)
    }
    @Test func phonesAndEmulators() {
        let d = DeviceReader.parse("R5 unauthorized usb:1-1 transport_id:4\nemulator-5554 device model:sdk\nR6 device model:SM_A528B transport_id:5\n", names: ["SM_A528B": "A52s"])
        #expect(d.map(\.name) == ["Device", "A52s"] && d[0].ready == false)
    }
    @Test func aDeviceThatHasNotAllowedThisMacCouldBeEither() {
        let s = Snapshot(devices: .seen(DeviceReader.parse("2G0Y unauthorized usb:2-1 transport_id:1\n", names: [:])))
        #expect(s.about(.headset, now: now) == "Your Device needs you to allow this Mac." && s.about(.phone, now: now) == s.about(.headset, now: now))
        // One that is known goes first.
        let both = Snapshot(devices: .seen(DeviceReader.parse("2G0Y unauthorized usb:2-1\nR6 device model:SM_A528B\n", names: [:])))
        #expect(both.about(.phone, now: now) == "Your SM A528B is connected by cable.")
    }
    @Test func saysWhereTheDeviceIs() {
        var s = Snapshot([Reading(uses: [.headset: Use(by: "Paper Boats VR", at: now.addingTimeInterval(-360))])], devices: .seen(DeviceReader.parse(quest, names: [:])))
        #expect(s.about(.headset, now: now) == "Paper Boats VR is using it, last 6 min ago.")
        #expect(s.about(.phone, now: now) == "Your phone is not connected." && s.about(.mac, now: now) == nil)
        s.uses = [:]
        #expect(s.about(.headset, now: now) == "Your Quest 3 is connected by cable.")
        s.devices = .unknown
        #expect(s.about(.headset, now: now) == "Can’t see your headset, because adb isn’t running.")
    }
    @Test func aMissingServerIsUnknown() async { #expect(await DeviceReader(port: 1).read() == .unknown) }
}
