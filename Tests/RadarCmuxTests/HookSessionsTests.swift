// MUTATION-VERIFIED: n/a: HookSessions.swift has no operators Muter mutates (0 mutants on 2026-12-02)
import RadarCmux
import RadarCore
import Testing

// `~/.cmuxterm/claude-hook-sessions.json`, built to `ClaudeHookSessionRecord` and the store that
// writes it (CLI/cmux.swift): `sessions` keyed by Claude's own session id. Ids and paths are made up.

private let otherUUID = "99999999-8888-7777-6666-555555555555"

private func record(transcript: String?) -> [String: Any?] {
    [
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

    struct TheStateFile {
        @Test func `lives in cmux's state directory under home`() {
            #expect(hookSessionsPath(home: "/Users/dev") == "/Users/dev/.cmuxterm/claude-hook-sessions.json")
        }
    }
}
