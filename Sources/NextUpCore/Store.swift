import Foundation

/// The only files Next Up writes: what you moved to tomorrow, and whether you know where it lives. It also reads your own names for projects there.
public struct Store {
    public static var folder: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Next Up") }

    public static func names(in folder: URL = folder) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appending(path: "names.json")))) ?? [:]
    }

    /// The first times it closes, the app shows that it went up into the menu bar.
    public struct Lesson: Codable, Equatable, Sendable {
        public private(set) var shown = 0, learned = false
        /// Always at the first close. After that until you find the tab yourself, three times at most.
        public var isOn: Bool { shown == 0 || (!learned && shown < 3) }
        public init() {}
        mutating func teach() { shown += 1 }
        /// Whether that was news. A click before the first lesson says nothing yet.
        mutating func find() -> Bool {
            guard shown > 0, !learned else { return false }
            learned = true
            return true
        }
    }
    public private(set) var lesson = Lesson()

    let file: URL
    /// Item id and when it comes back, in the order you moved them.
    public private(set) var later: [(id: String, until: Date)] = []
    private struct Saved: Codable { var id: String; var until: Date }

    public init(folder: URL = folder) {
        file = folder.appending(path: "tomorrow.json")
        later = ((try? JSONDecoder().decode([Saved].self, from: Data(contentsOf: file))) ?? []).map { ($0.id, $0.until) }
        lesson = (try? JSONDecoder().decode(Lesson.self, from: Data(contentsOf: lessonFile))) ?? Lesson()
    }

    private var lessonFile: URL { file.deletingLastPathComponent().appending(path: "lesson.json") }

    public mutating func taught() throws {
        lesson.teach()
        try write(lesson, to: lessonFile)
    }

    public mutating func foundTab() throws { if lesson.find() { try write(lesson, to: lessonFile) } }

    public mutating func putOff(_ id: String, now: Date = Date()) throws {
        later.removeAll { $0.id == id }
        later.append((id, Self.morning(after: now)))
        try save()
    }

    /// Brings back the last one you moved.
    public mutating func undo() throws -> String? {
        guard let last = later.popLast() else { return nil }
        try save()
        return last.id
    }

    public func hidden(now: Date = Date()) -> Set<String> { Set(later.filter { $0.until > now }.map(\.id)) }

    public mutating func tidy(now: Date = Date()) throws {
        guard later.contains(where: { $0.until <= now }) else { return }
        later.removeAll { $0.until <= now }
        try save()
    }

    /// Nine in the morning, at least six hours away. At 2 at night that is the same date.
    static func morning(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now.addingTimeInterval(6 * 3600), matching: DateComponents(hour: 9), matchingPolicy: .nextTime) ?? now.addingTimeInterval(86400)
    }

    private func save() throws {
        try write(later.map { Saved(id: $0.id, until: $0.until) }, to: file)
    }

    private func write(_ what: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(what).write(to: file, options: .atomic)
    }
}
