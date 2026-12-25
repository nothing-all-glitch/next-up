import Foundation

/// Reads agent sessions.
public actor SessionReader {
    private let claude: ClaudeSessions
    private let names: Names

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, names: Names = .standard) {
        claude = ClaudeSessions(home: home)
        self.names = names
    }

    /// `steps` also reads what each busy agent is doing. The closed panel does not need that.
    /// `awake` is when the Mac last woke up. `changed` are the files that have changed since the last reading, if that is known.
    public func read(now: Date = Date(), steps: Bool = true, awake: Date = .distantPast, changed: Set<String>? = nil) -> Reading {
        do { return try claude.read(names: names, now: now, steps: steps, awake: awake, changed: changed) } catch {
            if claude.isUsed { return Reading(problem: "Can’t read Claude sessions") }
            // Nothing is wrong on a Mac that has only Codex.
            return FileManager.default.fileExists(atPath: claude.home.appending(path: ".codex").path) ? Reading() : Reading(problem: "Can’t find Claude or Codex sessions on this Mac")
        }
    }

    func recent(now: Date, active start: Date) -> [(lane: Lane, file: URL?)] { claude.recent(names: names, now: now, active: start) }

    public func verdicts(_ ids: [String]) throws -> [String: Verdict] { try claude.verdicts(ids, now: Date()) }
}

/// Reads project notes. It is separate because macOS can hold it up while it asks you about the Desktop folder.
public actor NotesReader {
    private let notes: ProjectNotes?
    private let names: Names

    public init(names: Names = .standard) {
        notes = names.notes.map { ProjectNotes(root: URL(filePath: $0)) }
        self.names = names
    }

    public func read(now: Date = Date()) -> Reading {
        do { return Reading(items: try notes?.read(names: names, now: now) ?? []) } catch { return Reading(problem: "Can’t read your project notes") }
    }
}
