import Foundation

/// A file that another program adds lines to. Each line is read once.
struct Growing {
    /// The end of the last whole line that was read. Nothing until the file has been seen.
    private var at: UInt64?
    private var inode: ino_t = 0

    /// Hands over the whole lines that are new. A file that was replaced or got shorter counts as one never seen:
    /// `fresh` then says where in it to begin, and must forget what the old one said.
    /// Returns the last line if its end hasn't been written yet, or nothing if the file can't be read.
    mutating func more(_ file: URL, fresh: (FileHandle, UInt64) -> UInt64, line: (Data) -> Void) -> Data? {
        guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? h.close() }
        var s = stat()
        guard fstat(h.fileDescriptor, &s) == 0 else { return nil }
        let size = UInt64(s.st_size)
        // What was read ended with a line, so that is what must still be there.
        if at == nil || at! > size || inode != s.st_ino || (at! > 0 && Self.part(h, at! - 1, 1)?.first != 0x0A) { at = fresh(h, size) }
        inode = s.st_ino
        var here = at!, chunk: UInt64 = 4_000_000, rest = Data()
        while here < size {
            let done: Bool = autoreleasepool {
                let want = min(chunk, size - here)
                guard let data = Self.part(h, here, want), !data.isEmpty else { return true }
                guard let end = data.withUnsafeBytes({ $0.lastIndex(of: 0x0A) }) else {
                    // Either a line that is still being written, or one longer than was read.
                    if here + want >= size { rest = data; return true }
                    chunk *= 4
                    return false
                }
                // Freed line by line. macOS doesn't take freed memory back, so what piles up here would stay with the app.
                Self.lines(data, upTo: end + 1) { l in autoreleasepool { line(l) }; return true }
                here += UInt64(end + 1)
                return false
            }
            if done { break }
        }
        at = here
        return rest
    }

    /// The start of the first whole line in the last part of a file.
    static func lineStart(_ h: FileHandle, _ size: UInt64, last bytes: UInt64) -> UInt64 {
        guard size > bytes else { return 0 }
        var from = size - bytes
        while from < size, let d = part(h, from, min(64_000, size - from)), !d.isEmpty {
            if let n = d.withUnsafeBytes({ $0.firstIndex(of: 0x0A) }) { return from + UInt64(n + 1) }
            from += UInt64(d.count)
        }
        return size
    }

    static func part(_ h: FileHandle, _ from: UInt64, _ count: UInt64) -> Data? {
        try? h.seek(toOffset: from)
        return try? h.read(upToCount: Int(count))
    }

    /// Hands over the lines one by one, without copying, until told to stop.
    static func lines(_ data: Data, upTo end: Int, _ each: (Data) -> Bool) {
        data.withUnsafeBytes { b in
            guard let base = b.baseAddress else { return }
            var from = 0
            while from < end {
                let to = memchr(base + from, 0x0A, end - from).map { UnsafeRawPointer($0) - base } ?? end
                if to > from || from == 0, !each(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + from), count: to - from, deallocator: .none)) { return }
                from = to + 1
            }
        }
    }
}
