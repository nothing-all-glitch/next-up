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
    /// `awake` is when the Mac last woke up.
    public func read(now: Date = Date(), steps: Bool = true, awake: Date = .distantPast) -> Reading {
        do { return try claude.read(names: names, now: now, steps: steps, awake: awake) } catch { return Reading(problem: "Can’t read Claude sessions") }
    }

    public func verdicts(_ ids: [String]) throws -> [String: Verdict] { try claude.verdicts(ids, now: Date()) }
}

/// Reads project notes. It is separate because macOS can hold it up while it asks you about the Desktop folder.
public actor NotesReader {
    private let notes: ProjectNotes
    private let names: Names

    public init(names: Names = .standard) {
        notes = ProjectNotes(root: URL(filePath: names.root))
        self.names = names
    }

    public func read(now: Date = Date()) -> Reading {
        do { return Reading(items: try notes.read(names: names, now: now)) } catch { return Reading(problem: "Can’t read your project notes") }
    }
}
