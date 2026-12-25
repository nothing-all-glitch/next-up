import Foundation

/// Turns a session's folder into the name you know the project by.
public struct Names: Sendable {
    public var root: String
    public var own: [String: String]
    /// The folder whose projects can have notes, if there is one.
    var notes: String?
    public init(root: String, own: [String: String] = [:]) { self.root = root; self.own = own; notes = root }

    public static var standard: Names {
        standard(home: FileManager.default.homeDirectoryForCurrentUser, chosen: UserDefaults.standard.string(forKey: "projects"), own: Store.names())
    }

    /// Your projects are in the folder you chose, or in `Desktop/Development` if that exists. Otherwise they can be
    /// anywhere at home, and nobody has asked for notes.
    static func standard(home: URL, chosen: String?, own: [String: String]) -> Names {
        let usual = home.appending(path: "Desktop/Development").path
        if let chosen { return Names(root: (chosen as NSString).expandingTildeInPath, own: own) }
        if FileManager.default.fileExists(atPath: usual) { return Names(root: usual, own: own) }
        var n = Names(root: home.path, own: own)
        n.notes = nil
        return n
    }

    public func project(cwd: String, title: String) -> String {
        var path = cwd
        if path.contains("/.codex/worktrees/") { return folder((path as NSString).lastPathComponent) }
        if let r = path.range(of: "/.claude/worktrees/") ?? path.range(of: "/.claude-worktrees/") { path = String(path[..<r.lowerBound]) }
        // A session opened on the whole folder, or on a scratch one, is known by its title.
        if path == root || path.isEmpty || path.contains("/scratch-workspaces/") || !path.hasPrefix((root as NSString).deletingLastPathComponent) { return title }
        return folder((path as NSString).lastPathComponent)
    }

    public func folder(_ f: String) -> String { own[f] ?? Words.projectName(f) }
}
