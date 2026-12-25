import Foundation
import Testing
@testable import NextUpCore

@Suite("Reading only what is new") struct GrowingTests {
    let f = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString).jsonl")
    func add(_ s: String) throws {
        let h = try FileHandle(forWritingTo: f)
        try h.seekToEnd()
        try h.write(contentsOf: Data(s.utf8))
        try h.close()
    }
    func says(_ t: String) -> String { #"{"type":"assistant","timestamp":"2026-12-22T10:00:00.000Z","message":{"content":[{"type":"text","text":"\#(t)"}]}}"# + "\n" }
    let answer = #"{"type":"user","message":{"content":"Yes, do it."}}"# + "\n"

    @Test func eachLineComesOnce() throws {
        defer { try? FileManager.default.removeItem(at: f) }
        var g = Growing(), fresh = 0
        func next() -> [String] {
            var out: [String] = []
            let rest = g.more(f) { _, _ in fresh += 1; return 0 } line: { out.append(String(decoding: $0, as: UTF8.self)) }
            return out + ["|" + (rest.map { String(decoding: $0, as: UTF8.self) } ?? "none")]
        }
        #expect(next() == ["|none"])
        try "one\ntwo\nthr".write(to: f, atomically: false, encoding: .utf8)
        #expect(next() == ["one", "two", "|thr"])
        #expect(next() == ["|thr"])
        try add("ee\nfour\n")
        #expect(next() == ["three", "four", "|"] && fresh == 1)
        #expect(next() == ["|"])
        // Shorter than before.
        try "new\n".write(to: f, atomically: false, encoding: .utf8)
        #expect(next() == ["new", "|"] && fresh == 2)
        // Another file under the same name, and longer.
        try "another\nfile\n".write(to: f, atomically: true, encoding: .utf8)
        #expect(next() == ["another", "file", "|"] && fresh == 3)
        // Written over in place.
        try "a longer text than before\n".write(to: f, atomically: false, encoding: .utf8)
        #expect(next() == ["a longer text than before", "|"] && fresh == 4)
        // A line longer than one part.
        let long = String(repeating: "x", count: 9_000_000)
        try add(long + "\nend\n")
        #expect(next() == [long, "end", "|"] && fresh == 4)
    }

    @Test func beginsAtAWholeLine() throws {
        defer { try? FileManager.default.removeItem(at: f) }
        try "0123456789\nabc\ndef\n".write(to: f, atomically: true, encoding: .utf8)
        let h = try FileHandle(forReadingFrom: f)
        #expect(Growing.lineStart(h, 19, last: 100) == 0 && Growing.lineStart(h, 19, last: 12) == 11 && Growing.lineStart(h, 19, last: 6) == 15 && Growing.lineStart(h, 19, last: 2) == 19)
    }

    @Test func theEndOfATranscriptGoesOn() throws {
        defer { try? FileManager.default.removeItem(at: f) }
        let output = #"{"type":"user","message":{"content":[{"type":"tool_result","content":"\#(String(repeating: "x", count: 9000))"}]}}"# + "\n"
        try (says("Old. Shall I?") + String(repeating: output, count: 30)).write(to: f, atomically: true, encoding: .utf8)
        var end = Transcript.Follow()
        func next(deep: Bool = false) -> Ending { end.read(f, deep: deep) ?? Ending() }
        // The question is further back than what is read first.
        #expect(next().text == "Old. Shall I?")
        try add(answer)
        #expect(next().answered)
        let half = says("Built it. Merge?")
        try add(String(half.prefix(60)))
        #expect(next().answered)
        try add(String(half.dropFirst(60)))
        #expect(!next().answered && next().text == "Built it. Merge?")
        // It says the same as a reader that starts now.
        #expect(next(deep: true) == Transcript.ending(of: f))
        // A step can be moved on long after the list was written.
        try add(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"x__update_plan","input":{"items":[{"content":"One","status":"in_progress"},{"content":"Two","status":"pending"}]}}]}}"# + "\n")
        #expect(next(deep: true).step == "One")
        try add(String(repeating: output, count: 60) + #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"x__update_plan","input":{"advance":true}}]}}"# + "\n")
        #expect(next(deep: true).step == "Two")
    }

    @Test func onlyChangedRecordsAreRead() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "nextup-\(UUID().uuidString)"), fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        let app = ClaudeSessions(home: home), folder = app.recordsFolder.appending(path: "a/b")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        func path(_ id: String) -> String { folder.appending(path: "local_\(id).json").path }
        func write(_ id: String, _ title: String) throws { try #"{"sessionId":"\#(id)","cliSessionId":"c\#(id)","title":"\#(title)"}"#.write(toFile: path(id), atomically: true, encoding: .utf8) }
        func titles(_ changed: Set<String>?) throws -> [String] { try app.allRecords(changed: changed).map(\.title).sorted() }
        try write("1", "One"); try write("2", "Two")
        // The first time, the names of the changed files aren't enough.
        #expect(try titles([]) == ["One", "Two"])
        try write("1", "One again"); try write("3", "Three")
        #expect(try titles([]) == ["One", "Two"])
        #expect(try titles([path("1")]) == ["One again", "Two"])
        #expect(try titles([path("3"), folder.appending(path: "local_4.json.tmp").path, home.appending(path: ".claude/sessions/7.json").path]) == ["One again", "Three", "Two"])
        try fm.removeItem(atPath: path("2"))
        #expect(try titles([path("2")]) == ["One again", "Three"])
        // macOS couldn't name the files, so all are looked at.
        try write("1", "Last"); try fm.removeItem(atPath: path("3"))
        #expect(try titles(nil) == ["Last"])
        // Caught halfway through a write.
        try "{".write(toFile: path("1"), atomically: true, encoding: .utf8)
        #expect(try titles([path("1")]) == ["Last"])
        try fm.removeItem(at: app.recordsFolder)
        #expect(throws: ClaudeSessions.Failure.self) { try app.allRecords() }
    }

    @Test func theWatcherNamesTheFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "nextup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (seen, more) = AsyncStream.makeStream(of: Set<String>?.self)
        let w = Watcher([folder]) { more.yield($0) }
        try await Task.sleep(for: .milliseconds(300))
        try "x".write(to: folder.appending(path: "local_1.json"), atomically: false, encoding: .utf8)
        let stop = Task { try await Task.sleep(for: .seconds(5)); more.finish() }
        var found = false
        for await files in seen { if files?.contains(where: { $0.hasSuffix("/local_1.json") }) ?? false { found = true; break } }
        stop.cancel()
        withExtendedLifetime(w) {}
        #expect(found)
    }
}
