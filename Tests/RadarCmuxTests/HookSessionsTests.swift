// MUTATION-VERIFIED: n/a: HookSessions.swift has no operators Muter mutates (0 mutants on 2026-12-02)
import RadarCmux
import RadarCore
import Testing

// `~/.cmuxterm/claude-hook-sessions.json`, built to `ClaudeHookSessionRecord` and the store that
// writes it (CLI/cmux.swift): `sessions` keyed by Claude's own session id. Ids and paths are made up.

private let otherUUID = "99999999-8888-7777-6666-555555555555"

private func record(transcript: String?, pid: Any? = 4242, startSeconds: Any? = 1_795_514_000, startMicroseconds: Any? = 250_000)
    -> [String: Any?]
{
    [
        "pid": pid,
        "pidStartSeconds": startSeconds,
        "pidStartMicroseconds": startMicroseconds,
        "sessionId": claudeSessionUUID,
        "workspaceId": workspaceID,
        "surfaceId": surfaceID,
        "cwd": cwd,
        "transcriptPath": transcript,
        "lastBody": "Claude is waiting for your input",
        "startedAt": 1_795_514_000.5,
        "updatedAt": 1_795_514_400.25,
    ]
}

private func stateFile(_ sessions: [String: Any?]) -> String {
    json([
        "version": 1,
        "activeSessionsBySurface": [:] as [String: Any?],
        "activeSessionsByWorkspace": [:] as [String: Any?],
        "sessions": sessions,
    ])
}

enum HookSessionsTests {
    struct TranscriptPaths {
        @Test func `maps each session to its transcript under its claude workstream id`() {
            let paths = transcriptPaths(fromHookSessions: stateFile([claudeSessionUUID: record(transcript: "/tmp/t/one.jsonl")]))
            #expect(paths == [SessionID(sessionID): "/tmp/t/one.jsonl"])
        }

        @Test func `skips a session without a transcript`() {
            let paths = transcriptPaths(fromHookSessions: stateFile([
                claudeSessionUUID: record(transcript: "/tmp/t/one.jsonl"),
                otherUUID: record(transcript: nil),
            ]))
            #expect(paths.count == 1)
        }

        @Test func `skips an empty transcript path`() {
            #expect(transcriptPaths(fromHookSessions: stateFile([claudeSessionUUID: record(transcript: "")])).isEmpty)
        }

        @Test func `is empty for a file it can't read`() {
            #expect(transcriptPaths(fromHookSessions: "{ not json").isEmpty)
        }
    }

    struct AgentProcesses {
        private let running = AgentProcess(pid: 4242, startSeconds: 1_795_514_000, startMicroseconds: 250_000)

        private func process(_ fields: [String: Any?] = [:], of id: String = sessionID) -> AgentProcess? {
            var session = record(transcript: "/tmp/t/one.jsonl")
            session.merge(fields) { _, new in new }
            return agentProcess(of: SessionID(id), fromHookSessions: stateFile([claudeSessionUUID: session]))
        }

        @Test func `reads the session's pid and start time`() {
            #expect(process() == running)
        }

        @Test func `is nil for a session the file doesn't list`() {
            #expect(process(of: "claude-\(otherUUID)") == nil)
        }

        @Test func `is nil for a session that isn't Claude's`() {
            #expect(process(of: "codex-\(claudeSessionUUID)") == nil)
        }

        @Test func `is nil without a pid`() {
            #expect(process(["pid": nil]) == nil)
        }

        @Test func `is nil without a start time`() {
            #expect(process(["pidStartSeconds": nil]) == nil)
        }

        @Test func `is nil without the start time's microseconds`() {
            #expect(process(["pidStartMicroseconds": nil]) == nil)
        }

        @Test func `is nil for pid zero`() {
            #expect(process(["pid": 0]) == nil)
        }

        @Test func `reads pid one`() {
            #expect(process(["pid": 1])?.pid == 1)
        }

        @Test func `is nil for a pid too large for pid_t`() {
            #expect(process(["pid": 2_147_483_648]) == nil)
        }

        @Test func `reads the largest pid_t`() {
            #expect(process(["pid": 2_147_483_647])?.pid == 2_147_483_647)
        }

        @Test func `is nil for a negative start time`() {
            #expect(process(["pidStartSeconds": -1]) == nil)
        }

        @Test func `reads a start time of zero seconds`() {
            #expect(process(["pidStartSeconds": 0])?.startSeconds == 0)
        }

        @Test func `is nil for negative microseconds`() {
            #expect(process(["pidStartMicroseconds": -1]) == nil)
        }

        @Test func `reads zero microseconds`() {
            #expect(process(["pidStartMicroseconds": 0])?.startMicroseconds == 0)
        }

        @Test func `is nil for a full second of microseconds`() {
            #expect(process(["pidStartMicroseconds": 1_000_000]) == nil)
        }

        @Test func `reads the last microsecond of a second`() {
            #expect(process(["pidStartMicroseconds": 999_999])?.startMicroseconds == 999_999)
        }

        @Test func `is nil for a file it can't read`() {
            #expect(agentProcess(of: SessionID(sessionID), fromHookSessions: "{ not json") == nil)
        }
    }

    struct TypingIntoTheTab {
        private let recorded = AgentProcess(pid: 4242, startSeconds: 1_795_514_000, startMicroseconds: 250_000)

        @Test func `is allowed while the recorded process is running`() {
            #expect(canType(record: recorded, liveProcess: recorded))
        }

        @Test func `is refused when the process is gone`() {
            #expect(!canType(record: recorded, liveProcess: nil))
        }

        @Test func `is refused when another process reuses the pid`() {
            let reused = AgentProcess(pid: 4242, startSeconds: 1_795_599_000, startMicroseconds: 250_000)
            #expect(!canType(record: recorded, liveProcess: reused))
        }

        @Test func `is refused when the start differs by a microsecond`() {
            let reused = AgentProcess(pid: 4242, startSeconds: 1_795_514_000, startMicroseconds: 250_001)
            #expect(!canType(record: recorded, liveProcess: reused))
        }

        @Test func `is refused without a record`() {
            #expect(!canType(record: nil, liveProcess: recorded))
        }

        @Test func `is refused with neither`() {
            #expect(!canType(record: nil, liveProcess: nil))
        }
    }

    struct TheStateFile {
        @Test func `lives in cmux's state directory under home`() {
            #expect(hookSessionsPath(home: "/Users/dev") == "/Users/dev/.cmuxterm/claude-hook-sessions.json")
        }
    }
}
