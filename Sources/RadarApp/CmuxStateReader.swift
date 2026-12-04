internal import Darwin
internal import Foundation
internal import RadarCmux
internal import RadarCore

/// The end of a file, as read.
nonisolated struct FileTail: Equatable, Sendable {
    let text: String
    /// The read reached the start of the file: there is nothing further back.
    let wholeFile: Bool
}

/// cmux's Claude hook state file and the agents' transcripts: the text resolver's only file I/O.
/// Reading and parsing both happen here, off the main actor, and only the small results come
/// back. `DiskStateReader` reads the disk; tests use a fake. The parsing is pure, in RadarCmux.
nonisolated protocol CmuxStateReader: Sendable {
    /// Each session's transcript path from `~/.cmuxterm/claude-hook-sessions.json`, or nil when
    /// the file can't be read.
    func transcriptPaths() async -> [SessionID: String]?
    /// The transcript's last prompt and reply, or nil when it can't be read.
    func transcriptText(at path: String) async -> TranscriptText?
    /// Whether typing into `surfaceID` reaches the session's agent (docs/SPEC.md §4, `reply`).
    func agentCheck(_ id: SessionID, typingInto surfaceID: String) async -> AgentCheck
}

nonisolated struct DiskStateReader: CmuxStateReader {
    let home: String

    @concurrent
    func transcriptPaths() async -> [SessionID: String]? {
        guard let text = try? String(contentsOfFile: hookSessionsPath(home: home), encoding: .utf8) else {
            return nil
        }
        return RadarCmux.transcriptPaths(fromHookSessions: text)
    }

    @concurrent
    func transcriptText(at path: String) async -> TranscriptText? {
        readTranscript(path)
    }

    @concurrent
    func agentCheck(_ id: SessionID, typingInto surfaceID: String) async -> AgentCheck {
        let text = try? String(contentsOfFile: hookSessionsPath(home: home), encoding: .utf8)
        let record = text.flatMap { agentRecord(of: id, fromHookSessions: $0) }
        return checkAgent(record, typingInto: surfaceID, live: record.flatMap { runningProcess(pid: $0.process.pid) })
    }
}

/// The process running as `pid` now, with what decides whether it has its terminal; nil when there
/// is none. The identity is read the way cmux reads it (`AgentPIDProcessIdentity.init?(pid:)`,
/// Sources/AgentPIDProcessIdentity.swift:14 in cmux 0.64.22), so the two compare exactly.
nonisolated func runningProcess(pid: Int32) -> LiveProcess? {
    var info = proc_bsdinfo()
    let expected = Int32(MemoryLayout<proc_bsdinfo>.stride)
    guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, expected) == expected else {
        return nil
    }
    let identity = AgentProcess(pid: pid, startSeconds: Int64(info.pbi_start_tvsec), startMicroseconds: Int64(info.pbi_start_tvusec))
    return LiveProcess(
        identity: identity,
        status: info.pbi_status,
        group: info.pbi_pgid,
        terminal: info.e_tdev,
        terminalForegroundGroup: info.e_tpgid,
    )
}

/// The transcript's last prompt and reply: from its last `firstBytes`, or up to `maxBytes` when
/// those miss one.
nonisolated func readTranscript(
    _ path: String,
    firstBytes: Int = transcriptTailBytes,
    maxBytes: Int = transcriptMaxTailBytes,
) -> TranscriptText? {
    guard let tail = readTail(path, bytes: firstBytes) else {
        return nil
    }
    let text = transcriptText(tail.text)
    guard needsWiderRead(text), !tail.wholeFile, let wider = readTail(path, bytes: maxBytes) else {
        return text
    }
    return transcriptText(wider.text)
}

/// The last `bytes` of a file, without reading the rest: transcripts grow to many megabytes.
/// Decoded line by line, leniently: a read that starts mid-file drops the line it cut through,
/// and a line that isn't valid UTF-8 (such as one cut mid-character while the agent is still
/// writing it) is dropped alone instead of failing the whole read.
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
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).dropFirst(start == 0 ? 0 : 1)
        var text: [String] = []
        for line in lines {
            if let decoded = String(bytes: line, encoding: .utf8) {
                text.append(decoded)
            }
        }
        return FileTail(text: text.joined(separator: "\n"), wholeFile: start == 0)
    } catch {
        return nil
    }
}
