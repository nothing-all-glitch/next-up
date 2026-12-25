import CoreServices
import Foundation

/// Says when a file in one of the folders changes, so the list can follow within a second without constant checking.
public final class Watcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let changed: @Sendable (Set<String>?) -> Void

    /// `changed` gets the paths of the files, or nothing when macOS can't name them all.
    public init(_ folders: [URL], changed: @escaping @Sendable (Set<String>?) -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            Unmanaged<Watcher>.fromOpaque(info!).takeUnretainedValue().changed(Watcher.files(count, paths, flags))
        }, &context, folders.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "nextup.watch"))
        FSEventStreamStart(stream)
    }

    private static func files(_ count: Int, _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>) -> Set<String>? {
        // Something was dropped, or a whole folder came, went or was renamed.
        let unclear = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagItemIsDir
        let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
        var out = Set<String>()
        for i in 0..<count {
            guard flags[i] & UInt32(unclear) == 0 else { return nil }
            out.insert(String(cString: names[i]))
        }
        return out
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
