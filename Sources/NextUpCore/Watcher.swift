import CoreServices
import Foundation

/// Says when a file in one of the folders changes, so the list can follow within a second without constant checking.
public final class Watcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let changed: @Sendable () -> Void

    public init(_ folders: [URL], changed: @escaping @Sendable () -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            Unmanaged<Watcher>.fromOpaque(info!).takeUnretainedValue().changed()
        }, &context, folders.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "nextup.watch"))
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    /// The folders where Claude Code notes what its sessions are doing.
    public static func claudeFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [home.appending(path: ".claude/sessions"), home.appending(path: "Library/Application Support/Claude/claude-code-sessions")]
    }

    /// The folder where Codex writes its threads. It exists only if you use Codex.
    public static func codexFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] { [home.appending(path: ".codex/sessions")] }
}
