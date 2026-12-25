import Foundation
import NextUpCore

// Prints what the panel would show, for testing.
// With --endings and a JSON list of session ids, it prints how each ending is judged.
if let i = CommandLine.arguments.firstIndex(of: "--endings"), CommandLine.arguments.count > i + 1 {
    let ids = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(filePath: CommandLine.arguments[i + 1])))
    let all = try await SessionReader().verdicts(ids)
    for (n, id) in ids.enumerated() { print(n, all[id].map { "\($0)" } ?? "missing") }
    exit(0)
}

// With --watch and a number of minutes, it reports each session that changes sides, and how long that took to notice.
if let i = CommandLine.arguments.firstIndex(of: "--watch"), let minutes = Double(CommandLine.arguments.dropFirst(i + 1).first ?? "") {
    let (changes, more) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    let watcher = Watcher(Watcher.claudeFolders()) { _ in more.yield() }
    let reader = SessionReader(), end = Date().addingTimeInterval(minutes * 60)
    var known: [String: Bool] = [:]
    Task { try? await Task.sleep(for: .seconds(minutes * 60)); more.finish() }
    more.yield()
    for await _ in changes where Date() < end {
        let r = await reader.read(steps: false), at = Date()
        let sides = r.items.compactMap { i in i.session.map { ($0, true, i.project, i.since) } } + r.working.map { ($0.session, false, $0.project, $0.since) }
        for (id, yours, project, since) in sides {
            if let was = known[id], was != yours {
                print("\(at.formatted(date: .omitted, time: .standard)) \(project) went to \(yours ? "you" : "its agent"), noticed after \(String(format: "%.2f", at.timeIntervalSince(since))) s")
                fflush(stdout)
            }
            known[id] = yours
        }
        try? await Task.sleep(for: .milliseconds(400))
    }
    withExtendedLifetime(watcher) {}
    exit(0)
}

let t = Date()
let dayReader = DayReader()
async let sessions = SessionReader().read(now: t)
async let codex = CodexReader().read(now: t)
async let notes = NotesReader().read(now: t)
async let devices = DeviceReader().read()
let s = await Snapshot([sessions, codex, notes], devices: devices)
func ago(_ d: Date) -> String { Times.ago(d, t) }
for p in Place.allCases {
    let list = s.items.filter { $0.place == p }
    print("\n\(p.rawValue.uppercased()) \(list.count)\(s.about(p, now: t).map { "  (\($0))" } ?? "")")
    for i in list { print("  \(i.kind == .agent ? "stopped" : "note   ") \(ago(i.since)) | \(i.project)\(i.maker == .codex ? " in Codex" : "") | \(i.ask)\n          \(i.detail)") }
}
print("\nWORKING \(s.working.count)")
for w in s.working { print("  \(ago(w.since)) | \(w.project)\(w.maker == .codex ? " in Codex" : "") | \(w.doing)") }
for w in s.working where w.quiet != nil { print("  quiet \(ago(w.quiet!)) | \(w.project)") }
if CommandLine.arguments.contains("--day") {
    let a = Date(), read = await dayReader.read(now: t), b = Date(), again = await dayReader.read(now: Date()), c = Date()
    print(String(format: "\nTODAY from %d sessions, first read %.2f s, next %.3f s", again.count, b.timeIntervalSince(a), c.timeIntervalSince(b)))
    func hm(_ d: Date) -> String { Times.at(d, d) }
    let lanes = Day.lanes(read, s, now: t)
    for l in lanes { print("  \(l.project) | \(l.title) | \(l.state)\n    worked \(Times.length(l.total(.work))), waited \(Times.length(l.total(.wait))) | " + l.past.map { "\($0.kind == .work ? "W" : $0.kind == .wait ? "q" : $0.kind == .command ? "c" : "-")\(hm($0.from))-\(hm($0.to))" }.joined(separator: " ")) }
    let scale = DayScale(lanes, now: t, width: 400)
    print("  scale", scale.pieces.map { "\(hm($0.from))-\(hm($0.to)) \(Int($0.left))-\(Int($0.right))\($0.folded ? " folded" : "")" }, scale.ticks.map { hm($0.at) })
}
if !s.problems.isEmpty { print("\nPROBLEMS", s.problems) }
print(String(format: "\nread in %.2f s", Date().timeIntervalSince(t)))
