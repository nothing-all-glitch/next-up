import Foundation
import Testing
@testable import NextUpCore

private let zero = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10))!
private func at(_ minutes: Double) -> Date { zero.addingTimeInterval(minutes * 60) }
private func kinds(_ s: [Stretch]) -> [String] { s.map { "\($0.kind) \(Int($0.from.timeIntervalSince(zero) / 60))-\(Int($0.to.timeIntervalSince(zero) / 60))" } }

@Suite("A session's day") struct DiaryTests {
    private func day(_ beats: [(Diary.Beat, Double)]) -> [String] {
        var d = Diary()
        for (b, t) in beats { d.note(b, at: at(t)) }
        return kinds(d.stretches(since: at(0)))
    }

    @Test func workThenAQuestionThenWork() {
        #expect(day([(.prompt, 0), (.wrote(), 4), (.done(asks: true), 9), (.prompt, 40), (.wrote(), 45)]) == ["work 0-9", "wait 9-40", "work 40-45"])
    }
    @Test func aFinishedTurnDoesNotWait() {
        #expect(day([(.prompt, 0), (.done(asks: false), 9), (.prompt, 40), (.done(asks: false), 45)]) == ["work 0-9", "work 40-45"])
    }
    @Test func aQuestionCard() {
        #expect(day([(.prompt, 0), (.card, 5), (.wrote(), 11), (.done(asks: false), 15)]) == ["work 0-5", "wait 5-11", "work 11-15"])
    }
    @Test func closingWordsInTwoParts() {
        #expect(day([(.prompt, 0), (.done(asks: false), 9), (.done(asks: true), 9.02), (.prompt, 30), (.done(asks: false), 31)]) == ["work 0-9", "wait 9-30", "work 30-31"])
    }
    @Test func silenceInTheMiddle() {
        #expect(day([(.prompt, 0), (.wrote(), 5), (.wrote(), 14), (.wrote(), 30), (.done(asks: false), 33)]) == ["work 0-14", "quiet 14-30", "work 30-33"])
    }
    @Test func silenceWhileAHelperWorksIsNotSilence() {
        #expect(day([(.prompt, 0), (.wrote(helpers: ["a"]), 5), (.wrote(results: ["a"]), 35), (.done(asks: false), 36)]) == ["work 0-36"])
    }
    @Test func oneOfTwoHelpersIsBack() {
        let start: [(Diary.Beat, Double)] = [(.prompt, 0), (.wrote(helpers: ["a"]), 5), (.wrote(helpers: ["b"]), 5.1), (.wrote(), 6), (.wrote(results: ["a"]), 8)]
        #expect(day(start + [(.wrote(results: ["b"]), 28), (.done(asks: false), 29)]) == ["work 0-29"])
        // With both back, a silence is one again. A result can be dated a little too early.
        #expect(day(start + [(.wrote(results: ["b"]), 7.9), (.wrote(), 28), (.done(asks: false), 29)]) == ["work 0-8", "quiet 8-28", "work 28-29"])
    }
    @Test func aTurnThatWasCutOffDoesNotRunAllNight() {
        #expect(day([(.prompt, 0), (.wrote(), 5), (.prompt, 500), (.done(asks: false), 505)]) == ["work 0-5", "work 500-505"])
    }
    @Test func stoppedByHand() {
        #expect(day([(.prompt, 0), (.wrote(), 5), (.cut, 7), (.cut, 7.1), (.prompt, 20), (.wrote(), 22)]) == ["work 0-7", "work 20-22"])
    }
    @Test func copiesOfOldRecordsChangeNothing() {
        #expect(day([(.prompt, 0), (.done(asks: true), 9), (.prompt, 2), (.wrote(), 5), (.prompt, 40), (.done(asks: false), 41)]) == ["work 0-9", "wait 9-40", "work 40-41"])
    }
    @Test func aBlinkBetweenTwoWaits() {
        #expect(day([(.prompt, 0), (.done(asks: true), 5), (.prompt, 20), (.done(asks: true), 20.03), (.prompt, 30), (.done(asks: false), 32)]) == ["work 0-5", "wait 5-30", "work 30-32"])
    }

    @Test func linesOfATranscript() {
        func beat(_ s: String) -> Diary.Beat? { Transcript.beat(Data(s.utf8))?.0 }
        let t = #""timestamp":"2026-12-25T08:00:00.000Z""#
        #expect(beat(#"{"type":"user",\#(t),"message":{"content":"go on"}}"#) == .prompt)
        #expect(beat(#"{"type":"user",\#(t),"message":{"content":[{"type":"tool_result","tool_use_id":"a","content":"ok"}]}}"#) == .wrote(results: ["a"]))
        #expect(beat(#"{"type":"user",\#(t),"message":{"content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#) == .cut)
        #expect(beat(#"{"type":"assistant",\#(t),"message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done. Should I merge it?"}]}}"#) == .done(asks: true))
        #expect(beat(#"{"type":"assistant",\#(t),"message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done."}]}}"#) == .done(asks: false))
        #expect(beat(#"{"type":"assistant",\#(t),"message":{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"a","name":"Agent"},{"type":"tool_use","id":"b","name":"Bash"}]}}"#) == .wrote(helpers: ["a"]))
        #expect(beat(#"{"type":"assistant",\#(t),"message":{"stop_reason":"tool_use","content":[{"type":"tool_use","name":"AskUserQuestion"}]}}"#) == .card)
        #expect(beat(#"{"type":"assistant","isSidechain":true,\#(t),"message":{"content":[]}}"#) == nil)
        #expect(beat(#"{"type":"custom-title",\#(t)}"#) == nil)
    }

    @Test func followsAFileThatGrows() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: f) }
        func line(_ type: String, _ m: Double, _ rest: String) -> String { #"{"type":"\#(type)","timestamp":"\#(at(m).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))","message":{\#(rest)}}"# + "\n" }
        let ask = #""stop_reason":"end_turn","content":[{"type":"text","text":"Shall I?"}]"#
        // Yesterday's part is long enough that reading starts in the middle of the file.
        let old = String(repeating: line("user", -900, #""content":"\#(String(repeating: "x", count: 900))""#), count: 6000)
        let half = line("user", 40, #""content":"yes""#)
        try (old + line("user", 0, #""content":"go""#) + line("assistant", 9, ask) + half.prefix(50)).write(to: f, atomically: true, encoding: .utf8)
        var tail = Tail()
        tail.follow(f, since: at(-60), beat: Transcript.beat)
        #expect(kinds(tail.diary.stretches(since: at(-60))) == ["work 0-9"])
        let h = try FileHandle(forWritingTo: f)
        try h.seekToEnd()
        try h.write(contentsOf: Data((half.dropFirst(50) + line("assistant", 45, ask)).utf8))
        try h.close()
        tail.follow(f, since: at(-60), beat: Transcript.beat)
        #expect(kinds(tail.diary.stretches(since: at(-60))) == ["work 0-9", "wait 9-40", "work 40-45"])
    }
}

@Suite("Today") struct TodayTests {
    @Test func theDayStartsAtFour() {
        let c = Calendar.current
        func hour(_ h: Int, _ d: Int = 25) -> Date { c.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
        #expect(Day.start(hour(13)) == hour(4))
        #expect(Day.start(hour(1)) == hour(4, 24))
        #expect(Day.start(hour(4)) == hour(4))
    }

    @Test func theLiveListEndsEachLane() {
        func lane(_ id: String, _ past: [Stretch]) -> Lane { Lane(session: id, project: id, title: id, opens: nil, past: past) }
        let read = [lane("done", [Stretch(.work, at(0), at(20))]), lane("asks", [Stretch(.work, at(0), at(10))]), lane("works", [Stretch(.work, at(30), at(50))]),
                    lane("silent", [Stretch(.work, at(20), at(40))]), lane("old", []), lane("asked yesterday", [])]
        var s = Snapshot()
        s.items = [TurnItem(id: "1", kind: .agent, place: .mac, project: "", ask: "", detail: "", since: at(10), opens: nil, session: "asks"),
                   TurnItem(id: "2", kind: .agent, place: .mac, project: "", ask: "", detail: "", since: at(-900), opens: nil, session: "asked yesterday")]
        s.working = [WorkingAgent(session: "works", project: "", doing: "", since: at(30), opens: nil), WorkingAgent(session: "silent", project: "", doing: "", since: at(20), opens: nil, quiet: at(40))]
        let l = Day.lanes(read, s, now: at(60))
        // In the order in which they first worked. What did nothing today is left to the list.
        #expect(l.map(\.id) == ["asks", "done", "silent", "works"])
        #expect(kinds(l[0].past) == ["work 0-10", "wait 10-60"])
        #expect(kinds(l[2].past) == ["work 20-40", "quiet 40-60"] && l[2].state == .quiet(at(40)))
        #expect(Day.sentence(l, at: at(55)) == "1 working, 1 quiet, 1 waiting")
        #expect(kinds(l[3].past) == ["work 30-60"])
        #expect(l[1].state == .ended(at(20)))
        #expect(l[0].waited(at: at(20)) == 600 && l[0].waited(at: at(5)) == nil)
        #expect(Day.sentence(l, at: at(35)) == "2 working, 1 waiting")
        #expect(Day.sentence(l, at: at(-100)) == "Nothing going on")
    }

    @Test func sleepIsNotWork() {
        let read = [Lane(session: "a", project: "", title: "", opens: nil, past: [Stretch(.work, at(0), at(10))])]
        var s = Snapshot()
        s.working = [WorkingAgent(session: "a", project: "", doing: "", since: at(0), opens: nil)]
        #expect(kinds(Day.lanes(read, s, now: at(135), awake: at(130))[0].past) == ["work 0-10", "work 130-135"])
        s.working[0].quiet = at(130)
        #expect(kinds(Day.lanes(read, s, now: at(145), awake: at(130))[0].past) == ["work 0-10", "quiet 130-145"])
        // A sleep before its last message changes nothing.
        s.working[0].quiet = nil
        #expect(kinds(Day.lanes(read, s, now: at(15), awake: at(5))[0].past) == ["work 0-15"])
    }

    @Test func emptyHoursAreFolded() {
        let l = [Lane(session: "a", project: "", title: "", opens: nil, past: [Stretch(.work, at(0), at(30)), Stretch(.wait, at(30), at(330)), Stretch(.work, at(330), at(400))])]
        let s = DayScale(l, now: at(400), width: 400)
        #expect(s.pieces.map(\.folded) == [false, true, false])
        #expect(abs(s.pieces[1].right - s.pieces[1].left - DayScale.foldWidth) < 0.001 && abs(s.pieces.last!.right - 400) < 0.001)
        #expect(s.x(at(0)) == 0 && abs(s.x(at(400)) - 400) < 0.001)
        for m in stride(from: 0.0, through: 400, by: 13) { #expect(abs(s.date(s.x(at(m)))!.timeIntervalSince(at(m))) < 1) }
        #expect(s.ticks().allSatisfy { $0.1 > 6 && $0.1 < 394 } && s.ticks().count >= 2)
    }
    @Test func aFewMinutesInTheNightAreLeftOut() {
        func scale(_ early: Double) -> DayScale {
            DayScale([Lane(session: "a", project: "", title: "", opens: nil, past: [Stretch(.work, at(-300), at(-300 + early)), Stretch(.work, at(0), at(100))])], now: at(100), width: 200)
        }
        #expect(scale(5).pieces.count == 1 && scale(5).from == at(-5) && scale(5).x(at(-300)) == 0)
        // A real piece of work stays, behind a fold.
        #expect(scale(60).pieces.map(\.folded) == [false, true, false])
    }
    @Test func shortBreaksDontCutABar() {
        let l = Lane(session: "a", project: "", title: "", opens: nil, past: [Stretch(.work, at(0), at(5)), Stretch(.wait, at(5), at(9)), Stretch(.work, at(9), at(20)), Stretch(.command, at(20), at(29)), Stretch(.work, at(29), at(30)), Stretch(.wait, at(30), at(45)), Stretch(.work, at(45), at(50))])
        #expect(kinds(l.blocks) == ["work 0-30", "work 45-50"])
        // Only the picture joins them. The total counts work alone.
        #expect(l.total(.work) == 22 * 60)
    }
    @Test func aDayWithoutWork() {
        let s = DayScale([], now: at(0), width: 400)
        #expect(s.pieces.count == 1 && s.pieces[0].from == at(-60) && s.x(at(-30)) == 200)
    }

    @Test func quietFromTwelveMinutes() {
        #expect(Quiet.since(at(0), awake: .distantPast, now: at(11.9)) == nil)
        #expect(Quiet.since(at(0), awake: .distantPast, now: at(12)) == at(0))
        // Just awake, the agent gets its twelve minutes again.
        #expect(Quiet.since(at(0), awake: at(300), now: at(305)) == nil)
        #expect(Quiet.since(at(0), awake: at(300), now: at(313)) == at(300))
    }
    @Test func anAgentThatStoppedWriting() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)"), fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        let records = home.appending(path: "Library/Application Support/Claude/claude-code-sessions/a/b"), live = home.appending(path: ".claude/sessions"), project = home.appending(path: ".claude/projects/-u-Dev-orbit")
        let helpers = project.appending(path: "c1/subagents")
        for f in [records, live, helpers] { try fm.createDirectory(at: f, withIntermediateDirectories: true) }
        let now = Date()
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        func ms(_ d: Date) -> Int { Int(d.timeIntervalSince1970 * 1000) }
        try #"{"sessionId":"local_1","cliSessionId":"c1","title":"T","cwd":"/u/Dev/orbit","lastActivityAt":\#(ms(now))}"#.write(to: records.appending(path: "local_1.json"), atomically: true, encoding: .utf8)
        try #"{"hostSessionId":"local_1","pid":1,"status":"busy","promptedAt":\#(ms(ago(40))),"startedAt":\#(ms(ago(90)))}"#.write(to: live.appending(path: "1.json"), atomically: true, encoding: .utf8)
        // Its file was touched just now, but its last message is old.
        let stamp = ago(14).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        try #"{"type":"assistant","timestamp":"\#(stamp)","message":{"content":[{"type":"text","text":"Running it."}]}}"#.write(to: project.appending(path: "c1.jsonl"), atomically: true, encoding: .utf8)
        let reader = ClaudeSessions(home: home, alive: { _, _ in true })
        func quiet(awake: Date = .distantPast, steps: Bool = true) throws -> Date? {
            let r = try reader.read(names: Names(root: "/u/Dev"), now: now, steps: steps, awake: awake)
            #expect(r.working.count == 1)
            return r.working.first?.quiet
        }
        #expect(try abs(quiet()!.timeIntervalSince(ago(14))) < 1)
        #expect(try quiet(awake: ago(3)) == nil)
        // The closed panel doesn't read what was written since, so it goes by the date of the file.
        #expect(try quiet(steps: false) == nil)
        // A helper that still writes speaks for it.
        let h = helpers.appending(path: "agent-1.jsonl")
        try "{}".write(to: h, atomically: true, encoding: .utf8)
        #expect(try quiet() == nil)
        try fm.setAttributes([.modificationDate: ago(13)], ofItemAtPath: h.path)
        #expect(try abs(quiet()!.timeIntervalSince(ago(13))) < 1)
    }
    @Test func lengths() {
        #expect(Times.length(20) == "1 min" && Times.length(59 * 60) == "59 min" && Times.length(7200) == "2 h" && Times.length(8000) == "2 h 13 min")
    }
}
