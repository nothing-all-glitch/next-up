import Foundation

/// Reads "Waiting on the owner" lists in each project's STATE.md. It never changes them.
final class ProjectNotes {
    struct Entry: Equatable { var text: String; var lead: String?; var line: Int; var headsetHeading = false }
    let root: URL
    private var files: [URL] = []
    private var listed = Date.distantPast
    private var cache: [String: (Date, [TurnItem])] = [:]

    init(root: URL) { self.root = root }

    func read(names: Names, now: Date) throws -> [TurnItem] {
        if now.timeIntervalSince(listed) > 600 { files = try find(root, depth: 3); listed = now }
        return files.flatMap { f -> [TurnItem] in
            let when = modified(f)
            if let old = cache[f.path], old.0 == when { return old.1 }
            guard let text = try? String(contentsOf: f, encoding: .utf8) else { return cache[f.path]?.1 ?? [] }
            let items = Self.items(text, file: f, names: names) { Self.blame(f, $0) ?? when }
            cache[f.path] = (when, items)
            return items
        }
    }

    private func find(_ dir: URL, depth: Int) throws -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        for sub in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles) {
            guard (try? sub.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true, sub.lastPathComponent != "node_modules" else { continue }
            if let f = ["STATE.md", "docs/STATE.md"].map({ sub.appending(path: $0) }).first(where: { fm.fileExists(atPath: $0.path) }) {
                out.append(f)
            } else if depth > 1 {
                out += (try? find(sub, depth: depth - 1)) ?? []
            }
        }
        return out
    }

    /// One row for each project and place: the first thing on the list, and how many follow.
    static func items(_ text: String, file: URL, names: Names, dated: (Int) -> Date) -> [TurnItem] {
        let folder = file.deletingLastPathComponent().lastPathComponent == "docs" ? file.deletingLastPathComponent().deletingLastPathComponent() : file.deletingLastPathComponent()
        let vr = file.path.contains("/quest-vr/")
        let groups = Dictionary(grouping: entries(text).filter { !skippable($0.text) }) { place($0, vr: vr) }
        return Place.allCases.compactMap { p in
            guard let list = groups[p], let first = list.first else { return nil }
            let ask = short(first)
            let more = list.count > 1 ? "\(list.count - 1) more on the list. " : ""
            let since = askedDate(first.text) ?? dated(first.line)
            return TurnItem(id: "note:\(folder.lastPathComponent):\(p.rawValue):\(ask.stableHash)", kind: .note, place: p, project: names.folder(folder.lastPathComponent),
                            ask: ask, detail: rest(first, ask) + more + "Written in \(file.lastPathComponent).", since: since, opens: file)
        }
    }

    static func entries(_ text: String) -> [Entry] {
        var out: [Entry] = [], level = 0, headset = false
        for (n, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(raw)
            if let h = line.firstMatch(of: /^(#{1,6})\s+(.*)$/) {
                let depth = h.1.count
                if h.2.contains(/(?i)waiting (on|for) (the )?(owner|you)\b/), !h.2.contains(/(?i)\bdone\b|—/) {
                    level = depth
                    headset = h.2.localizedCaseInsensitiveContains("headset")
                } else if level > 0, depth <= level { level = 0 }
                continue
            }
            if let m = line.firstMatch(of: /(?i)^\s*(?:[-*]\s+)?(?:\*\*)?Waiting on the owner:(?:\*\*)?\s*(.+)$/) {
                out.append(Entry(text: Words.plain(String(m.1)), lead: nil, line: n + 1))
                continue
            }
            guard level > 0 else { continue }
            if line.contains(/^(?:[-*]|\d+[.)])\s+/) {
                let lead = line.firstMatch(of: /^(?:[-*]|\d+[.)])\s+\*\*(.+?)\*\*/).map { Words.plain(String($0.1)).trimmingCharacters(in: CharacterSet(charactersIn: ".:")) }
                out.append(Entry(text: Words.plain(line), lead: lead, line: n + 1, headsetHeading: headset))
            } else if line.hasPrefix("  "), let last = out.indices.last, !line.contains(/^\s+(?:[-*]|\d+[.)])\s+/) {
                out[last].text += " " + Words.plain(line)
            }
        }
        return out
    }

    static func skippable(_ t: String) -> Bool {
        t.contains(/(?i)^(nothing\b|optional\b|none\b|\[x\]|~~)/) || t.contains(/(?i)\bmay veto\b|\byours to veto\b/)
    }

    static func place(_ e: Entry, vr: Bool) -> Place {
        if e.headsetHeading || e.text.contains(/(?i)\bheadset\b|\bin VR\b/) { return .headset }
        if e.text.contains(/(?i)\bphone\b|\bA52s\b/) { return .phone }
        if vr, e.text.contains(/(?i)\bchecks?\b|\bfeels?\b|\bplaytest\b/), !e.text.contains(/(?i)\bpolicy\b|\brelease\b|\bstore\b/) { return .headset }
        return .mac
    }

    /// The gist of an entry: its bold lead, or its first sentence without asides.
    static func short(_ e: Entry) -> String {
        var t = e.lead ?? sentence(e.text)
        if t.count > 80 { t = t.replacing(/\s*\([^)]*\)/, with: "") }
        if t.count > 80, let m = t.firstMatch(of: /^(.{20,}?)[:;]\s/) { t = String(m.1) }
        t = Words.clip(t)
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    static func sentence(_ t: String) -> String {
        if let m = t.firstMatch(of: /^(.{12,}?[.?!])(?:\s|$)/) { return String(m.1).trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        return t
    }

    private static func rest(_ e: Entry, _ ask: String) -> String {
        let whole = e.text.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        guard whole.count > ask.count + 4 else { return "" }
        // When the row already shows the opening words, go on from there.
        let after = whole.lowercased().hasPrefix(ask.lowercased()) ? String(whole.dropFirst(ask.count)) : whole
        let tail = after.trimmingCharacters(in: CharacterSet(charactersIn: " .:?;,"))
        guard !tail.isEmpty else { return "" }
        let c = Words.clip(tail.prefix(1).uppercased() + tail.dropFirst(), 150)
        return c.hasSuffix("…") || c.hasSuffix(".") ? c + " " : c + ". "
    }

    static func askedDate(_ t: String) -> Date? {
        guard let m = t.firstMatch(of: /(?i)\basked (\d{4})-(\d{2})-(\d{2})/) else { return nil }
        return Calendar.current.date(from: DateComponents(year: Int(m.1), month: Int(m.2), day: Int(m.3), hour: 12))
    }

    /// When the line was written, from git. Reading history changes nothing.
    static func blame(_ f: URL, _ line: Int) -> Date? {
        guard let out = Shell.run("/usr/bin/git", ["-C", f.deletingLastPathComponent().path, "--no-optional-locks", "blame", "--porcelain", "-L", "\(line),\(line)", "--", f.lastPathComponent]),
              let m = out.firstMatch(of: /(?m)^author-time (\d+)/), !out.hasPrefix("0000000000"), let s = Double(m.1) else { return nil }
        return Date(timeIntervalSince1970: s)
    }
}

enum Shell {
    static func run(_ tool: String, _ args: [String], seconds: Double = 5) -> String? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(filePath: tool)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
