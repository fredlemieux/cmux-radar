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
    /// The tab the agent last ran in. cmux rewrites it on every hook (CLI/cmux.swift:1086-1088).
    let surfaceId: String?
    /// The agent process (`CMUX_CLAUDE_PID`) and its start time, which tells a reused pid apart.
    let pid: Int?
    let pidStartSeconds: Int64?
    let pidStartMicroseconds: Int64?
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
