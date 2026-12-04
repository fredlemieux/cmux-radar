public import RadarCore

/// cmux's Claude hook state file, `~/.cmuxterm/claude-hook-sessions.json`. cmux's CLI writes it
/// from Claude's hooks (`ClaudeHookSessionStore`, CLI/cmux.swift). Undocumented and internal
/// (docs/SPEC.md §9), so only the fields Radar needs are read.
struct WireHookSessions: Decodable {
    /// Keyed by Claude's own session id (`ClaudeHookSessionRecord.sessionId`).
    let sessions: [String: WireHookSession]?
}

struct WireHookSession: Decodable {
    let transcriptPath: String?
    /// The agent process (`CMUX_CLAUDE_PID`) and its start time, which tells a reused pid apart.
    let pid: Int?
    let pidStartSeconds: Int64?
    let pidStartMicroseconds: Int64?
}

/// A process by pid and start time, as cmux records it (`AgentPIDProcessIdentity`,
/// Sources/AgentPIDProcessIdentity.swift in cmux 0.64.22). Two processes that share a pid never
/// share a start time.
public struct AgentProcess: Equatable, Sendable {
    public let pid: Int32
    public let startSeconds: Int64
    public let startMicroseconds: Int64

    public init(pid: Int32, startSeconds: Int64, startMicroseconds: Int64) {
        self.pid = pid
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }
}

/// The agent process cmux recorded for a Claude session, or nil when the file doesn't list it or
/// the record is incomplete or out of range. Checked the way cmux checks it before restoring a
/// session (Sources/RestorableAgentSession.swift:1179-1195 in cmux 0.64.22).
public func agentProcess(of id: SessionID, fromHookSessions text: String) -> AgentProcess? {
    let prefix = "claude-"
    guard id.rawValue.hasPrefix(prefix),
          let record = decodeLine(WireHookSessions.self, from: text)?.sessions?[String(id.rawValue.dropFirst(prefix.count))],
          let pid = record.pid, pid > 0, pid <= Int(Int32.max),
          let seconds = record.pidStartSeconds, seconds >= 0,
          let microseconds = record.pidStartMicroseconds, microseconds >= 0, microseconds < 1_000_000
    else {
        return nil
    }
    return AgentProcess(pid: Int32(pid), startSeconds: seconds, startMicroseconds: microseconds)
}

/// Whether Radar may type into a session's tab: the process cmux recorded is the one running now.
/// Anything unknown refuses: a missing record, a pid that isn't running, or a reused pid (a
/// different start time). An exited agent leaves its tab at a shell prompt, which would run the
/// text as a command.
public func canType(record: AgentProcess?, liveProcess: AgentProcess?) -> Bool {
    guard let record else {
        return false
    }
    return liveProcess == record
}

/// Where cmux keeps the file, under the user's home directory.
public func hookSessionsPath(home: String) -> String {
    home + "/.cmuxterm/claude-hook-sessions.json"
}

/// Each session's transcript path, keyed by Radar's session id. cmux names a Claude session's
/// workstream `claude-<Claude's session id>` (the hook bridge's `"\(source)-\(sessionId)"`), while
/// this file keys it by Claude's id alone. Empty when the file can't be read.
public func transcriptPaths(fromHookSessions text: String) -> [SessionID: String] {
    var paths: [SessionID: String] = [:]
    for (claudeID, session) in decodeLine(WireHookSessions.self, from: text)?.sessions ?? [:] {
        if let path = session.transcriptPath, !path.isEmpty {
            paths[SessionID("claude-" + claudeID)] = path
        }
    }
    return paths
}
