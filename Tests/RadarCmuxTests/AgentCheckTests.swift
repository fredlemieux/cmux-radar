// MUTATION-VERIFIED: killed 15/15 mutants on 2026-12-04 (AgentCheck.swift)
import RadarCmux
import RadarCore
import Testing

// `~/.cmuxterm/claude-hook-sessions.json` records, built to `ClaudeHookSessionRecord` (CLI/cmux.swift
// in cmux 0.64.22), and kernel process facts as `proc_bsdinfo` reports them. Ids, pids and times are
// made up.

private let otherUUID = "99999999-8888-7777-6666-555555555555"
private let recorded = AgentProcess(pid: 4242, startSeconds: 1_795_514_000, startMicroseconds: 250_000)
private let terminal: UInt32 = 0x1000_0012

private func stateFile(_ fields: [String: Any?] = [:], key: String = claudeSessionUUID) -> String {
    var record: [String: Any?] = [
        "sessionId": key,
        "workspaceId": workspaceID,
        "surfaceId": surfaceID,
        "cwd": cwd,
        "pid": 4242,
        "pidStartSeconds": 1_795_514_000,
        "pidStartMicroseconds": 250_000,
        "startedAt": 1_795_514_000.5,
        "updatedAt": 1_795_514_400.25,
    ]
    record.merge(fields) { _, new in new }
    return json(["version": 1, "sessions": [key: record]])
}

private func record(_ fields: [String: Any?] = [:], of id: String = sessionID) -> AgentRecord? {
    agentRecord(of: SessionID(id), fromHookSessions: stateFile(fields))
}

/// The recorded agent, alive and in the foreground of its terminal, unless a test says otherwise.
private func live(
    _ identity: AgentProcess = recorded,
    status: UInt32 = 3,
    group: UInt32 = 4242,
    terminal tty: UInt32 = terminal,
    foreground: UInt32 = 4242,
) -> LiveProcess {
    LiveProcess(identity: identity, status: status, group: group, terminal: tty, terminalForegroundGroup: foreground)
}

private let inTheTab = AgentRecord(process: recorded, surfaceID: surfaceID)

private func check(
    _ record: AgentRecord? = inTheTab,
    typingInto surface: String = surfaceID,
    live process: LiveProcess? = live(),
) -> AgentCheck {
    checkAgent(record, typingInto: surface, live: process)
}

enum AgentCheckTests {
    struct ReadingTheRecord {
        @Test func `reads the session's pid and start time`() {
            #expect(record()?.process == recorded)
        }

        @Test func `reads the tab the agent last ran in`() {
            #expect(record()?.surfaceID == surfaceID)
        }

        @Test func `reads a record without a tab`() {
            #expect(record(["surfaceId": nil])?.surfaceID == nil)
        }

        @Test func `is nil for a session the file doesn't list`() {
            #expect(record(of: "claude-\(otherUUID)") == nil)
        }

        @Test func `is nil for a session that isn't Claude's`() {
            #expect(record(of: "codex-\(claudeSessionUUID)") == nil)
        }

        @Test func `is nil without a pid`() {
            #expect(record(["pid": nil]) == nil)
        }

        @Test func `is nil without a start time`() {
            #expect(record(["pidStartSeconds": nil]) == nil)
        }

        @Test func `is nil without the start time's microseconds`() {
            #expect(record(["pidStartMicroseconds": nil]) == nil)
        }

        @Test func `is nil for pid zero`() {
            #expect(record(["pid": 0]) == nil)
        }

        @Test func `reads pid one`() {
            #expect(record(["pid": 1])?.process.pid == 1)
        }

        @Test func `is nil for a pid too large for pid_t`() {
            #expect(record(["pid": 2_147_483_648]) == nil)
        }

        @Test func `reads the largest pid_t`() {
            #expect(record(["pid": 2_147_483_647])?.process.pid == 2_147_483_647)
        }

        @Test func `is nil for a negative start time`() {
            #expect(record(["pidStartSeconds": -1]) == nil)
        }

        @Test func `reads a start time of zero seconds`() {
            #expect(record(["pidStartSeconds": 0])?.process.startSeconds == 0)
        }

        @Test func `is nil for negative microseconds`() {
            #expect(record(["pidStartMicroseconds": -1]) == nil)
        }

        @Test func `reads zero microseconds`() {
            #expect(record(["pidStartMicroseconds": 0])?.process.startMicroseconds == 0)
        }

        @Test func `is nil for a full second of microseconds`() {
            #expect(record(["pidStartMicroseconds": 1_000_000]) == nil)
        }

        @Test func `reads the last microsecond of a second`() {
            #expect(record(["pidStartMicroseconds": 999_999])?.process.startMicroseconds == 999_999)
        }

        @Test func `is nil for a file it can't read`() {
            #expect(agentRecord(of: SessionID(sessionID), fromHookSessions: "{ not json") == nil)
        }
    }

    struct CheckingTheAgent {
        @Test func `lets Radar type while the recorded agent has its tab's terminal`() {
            #expect(check() == .running)
        }

        @Test func `matches the tab whatever the case of its id`() {
            #expect(check(typingInto: surfaceID.lowercased()) == .running)
        }

        @Test func `can't confirm a session without a record`() {
            #expect(check(nil) == .unconfirmed)
        }

        @Test func `can't confirm a record without a tab`() {
            #expect(check(AgentRecord(process: recorded, surfaceID: nil)) == .unconfirmed)
        }

        @Test func `refuses a tab the agent no longer runs in`() {
            #expect(check(typingInto: "CCCCCCCC-0000-0000-0000-000000000003") == .otherTab)
        }

        @Test func `refuses when no process has the pid`() {
            #expect(check(live: nil) == .exited)
        }

        @Test func `refuses a zombie`() {
            #expect(check(live: live(status: 5)) == .exited)
        }

        @Test func `refuses a process that reuses the pid`() {
            let reused = AgentProcess(pid: 4242, startSeconds: 1_795_599_000, startMicroseconds: 250_000)
            #expect(check(live: live(reused)) == .pidReused)
        }

        @Test func `refuses a start time one microsecond off`() {
            let reused = AgentProcess(pid: 4242, startSeconds: 1_795_514_000, startMicroseconds: 250_001)
            #expect(check(live: live(reused)) == .pidReused)
        }

        @Test func `refuses a suspended agent`() {
            #expect(check(live: live(status: 4)) == .suspended)
        }

        @Test func `refuses when another group has the terminal`() {
            #expect(check(live: live(foreground: 5151)) == .notInForeground)
        }

        @Test func `refuses an agent without a terminal`() {
            #expect(check(live: live(terminal: noTerminal)) == .notInForeground)
        }

        @Test func `refuses a terminal with no foreground group`() {
            #expect(check(live: live(group: 0, foreground: 0)) == .notInForeground)
        }

        @Test func `lets Radar type into a running agent`() {
            #expect(check(live: live(status: 2)) == .running)
        }
    }
}
