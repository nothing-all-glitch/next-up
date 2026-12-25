import Foundation

/// Turns a session's folder into the name you know the project by.
public struct Names: Sendable {
    public var root: String
    public var own: [String: String]
    public init(root: String, own: [String: String] = [:]) { self.root = root; self.own = own }

    public static var standard: Names {
        Names(root: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Desktop/Development").path, own: Store.names())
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
