internal import Foundation
internal import RadarCmux

/// The end of a file, as read.
nonisolated struct FileTail: Equatable, Sendable {
    let text: String
    /// The read reached the start of the file: there is nothing further back.
    let wholeFile: Bool
}

/// cmux's Claude hook state file and the agents' transcripts: the text resolver's only file I/O.
/// `DiskStateReader` reads the disk; tests use a fake. Parsing is pure, in RadarCmux.
nonisolated protocol CmuxStateReader: Sendable {
    /// `~/.cmuxterm/claude-hook-sessions.json`, or nil when it can't be read.
    func hookSessions() async -> String?
    /// The last `bytes` of the file at `path`, or nil when it can't be read.
    func tail(of path: String, bytes: Int) async -> FileTail?
}

/// Reads off the main actor: these are nonisolated async calls.
nonisolated struct DiskStateReader: CmuxStateReader {
    let home: String

    func hookSessions() async -> String? {
        try? String(contentsOfFile: hookSessionsPath(home: home), encoding: .utf8)
    }

    func tail(of path: String, bytes: Int) async -> FileTail? {
        readTail(path, bytes: bytes)
    }
}

/// The last `bytes` of a file, without reading the rest: transcripts grow to many megabytes. A
/// read that starts mid-file drops the line it cut through (up to its newline), which may also
/// have cut a multi-byte character in half. Nil when the rest isn't UTF-8.
nonisolated func readTail(_ path: String, bytes: Int) -> FileTail? {
    guard let handle = FileHandle(forReadingAtPath: path) else {
        return nil
    }
    defer { try? handle.close() }
    do {
        let size = try handle.seekToEnd()
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try handle.seek(toOffset: start)
        let data = try handle.readToEnd() ?? Data()
        let lines = start == 0 ? data : data.drop { $0 != UInt8(ascii: "\n") }
        return String(bytes: lines, encoding: .utf8).map { FileTail(text: $0, wholeFile: start == 0) }
    } catch {
        return nil
    }
}
