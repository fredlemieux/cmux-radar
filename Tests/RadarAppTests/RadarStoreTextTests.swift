// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCmux
import RadarCore
import RadarUI
import Testing

// Synthetic cmux frames, state file and transcript, built to the shapes the RadarCmux tests pin.

private let claudeID = "11111111-2222-3333-4444-555555555555"
private let sessionID = "claude-\(claudeID)"
private let id = SessionID(sessionID)

private func hookFrame(_ hook: String, phase: String, seq: UInt64) -> CmuxStreamUpdate {
    let payload = #"{"session_id":"\#(sessionID)","hook_event_name":"\#(hook)","cwd":"/work/api","phase":"\#(phase)","#
        + #""surface_id":"S1","workspace_id":"W1"}"#
    return .line(
        #"{"type":"event","seq":\#(seq),"name":"agent.hook.\#(hook)","occurred_at":"2026-11-24T10:00:00Z","#
            + #""workspace_id":"W1","surface_id":"S1","payload":\#(payload)}"#,
    )
}

private func prompted(seq: UInt64) -> CmuxStreamUpdate {
    hookFrame("UserPromptSubmit", phase: "received", seq: seq)
}

private func stopped(seq: UInt64) -> CmuxStreamUpdate {
    hookFrame("Stop", phase: "completed", seq: seq)
}

private func ended(seq: UInt64) -> CmuxStreamUpdate {
    hookFrame("SessionEnd", phase: "received", seq: seq)
}

private func ack(nextSeq: UInt64, gap: Bool = false) -> CmuxStreamUpdate {
    .line(#"{"type":"ack","boot_id":"b1","resume":{"gap":\#(gap),"next_seq":\#(nextSeq)}}"#)
}

private let hookSessions = #"{"version":1,"sessions":{"\#(claudeID)":{"sessionId":"\#(claudeID)","transcriptPath":"/tmp/t/one.jsonl"}}}"#

private let prompt = #"{"type":"user","message":{"role":"user","content":"Fix the login bug."}}"#
private let reply = #"{"type":"assistant","message":{"id":"msg_1","role":"assistant","#
    + #""content":[{"type":"text","text":"Fixed.\n\n1. Ship\n2. Wait"}]}}"#

private func tail(_ lines: String..., wholeFile: Bool = false) -> FileTail {
    FileTail(text: lines.joined(separator: "\n"), wholeFile: wholeFile)
}

private func tree(title: String) -> String {
    #"{"id":"1","ok":true,"result":{"windows":[{"workspaces":[{"id":"W1","title":"Group 1","#
        + #""panes":[{"surfaces":[{"id":"S1","title":"\#(title)"}]}]}]}]}}"#
}

private let unreadable = #"{"id":"1","ok":false,"error":{"code":"internal_error","message":"busy"}}"#

@MainActor
private func store(
    files: FakeStateReader = FakeStateReader(hookSessions: hookSessions, tails: [transcriptTailBytes: tail(prompt, reply)]),
    tree treeReply: String = tree(title: "✳ Fix the login bug"),
) -> RadarStore {
    let transport = FakeTransport(replies: ["system.tree": [treeReply], "feed.list": [#"{"ok":true,"result":{"items":[]}}"#]])
    return RadarStore(client: transport, home: "/home/tester", files: files, textDelay: .seconds(3600))
}

@MainActor
private func finishedTurn(_ radar: RadarStore) async {
    await radar.handle(prompted(seq: 1))
    await radar.handle(stopped(seq: 2))
    await radar.resolveQueuedText()
}

@MainActor
enum RadarStoreTextTests {
    @MainActor
    struct AfterATurnEnds {
        @Test func `shows the agent's last message`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.state.sessions[id]?.lastAgentMessage == "Fixed.\n\n1. Ship\n2. Wait")
        }

        @Test func `shows the user's last prompt`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.state.sessions[id]?.lastUserMessage == "Fix the login bug.")
        }

        @Test func `titles the session after its cmux tab`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.state.sessions[id]?.title == "Fix the login bug")
        }

        @Test func `fills the card's summary and reply chips`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.cards.first?.replies.count == 2)
        }

        @Test func `keeps the folder name when cmux can't list its tabs`() async {
            let radar = store(tree: unreadable)
            await finishedTurn(radar)
            #expect(radar.state.sessions[id]?.title == "api")
        }
    }

    @MainActor
    struct ReadingCheaply {
        @Test func `reads nothing before a session appears`() async {
            let files = FakeStateReader(hookSessions: hookSessions)
            let radar = store(files: files)
            await radar.handle(ack(nextSeq: 10))
            await radar.resolveQueuedText()
            #expect(files.tailReads.isEmpty)
        }

        @Test func `reads a session once for a burst of events`() async {
            let files = FakeStateReader(hookSessions: hookSessions, tails: [transcriptTailBytes: tail(prompt, reply)])
            let radar = store(files: files)
            await radar.handle(prompted(seq: 1))
            await radar.handle(stopped(seq: 2))
            await radar.handle(prompted(seq: 3))
            await radar.handle(stopped(seq: 4))
            await radar.resolveQueuedText()
            #expect(files.tailReads == [transcriptTailBytes])
        }

        @Test func `reads further back when the first tail holds no reply`() async {
            let files = FakeStateReader(hookSessions: hookSessions, tails: [
                transcriptTailBytes: tail(prompt),
                transcriptMaxTailBytes: tail(reply, prompt),
            ])
            let radar = store(files: files)
            await finishedTurn(radar)
            #expect(radar.state.sessions[id]?.lastAgentMessage == "Fixed.\n\n1. Ship\n2. Wait")
        }

        @Test func `doesn't read further back than the start of the file`() async {
            let files = FakeStateReader(hookSessions: hookSessions, tails: [transcriptTailBytes: tail(prompt, wholeFile: true)])
            let radar = store(files: files)
            await finishedTurn(radar)
            #expect(files.tailReads == [transcriptTailBytes])
        }

        @Test func `reads every live session again after a resume gap`() async {
            let files = FakeStateReader(hookSessions: hookSessions, tails: [transcriptTailBytes: tail(prompt, reply)])
            let radar = store(files: files)
            await radar.handle(ack(nextSeq: 1))
            await finishedTurn(radar)
            await radar.handle(ack(nextSeq: 20, gap: true))
            await radar.resolveQueuedText()
            #expect(files.tailReads.count == 2)
        }
    }

    @MainActor
    struct EdgeRules {
        @Test func `reads nothing for a session that ended before the read`() async {
            let files = FakeStateReader(hookSessions: hookSessions, tails: [transcriptTailBytes: tail(prompt, reply)])
            let radar = store(files: files)
            await radar.handle(prompted(seq: 1))
            await radar.handle(ended(seq: 2))
            await radar.resolveQueuedText()
            #expect(files.tailReads.isEmpty)
        }

        @Test func `never revives an ended session`() async {
            let radar = store()
            await radar.handle(prompted(seq: 1))
            await radar.handle(ended(seq: 2))
            await radar.resolveQueuedText()
            #expect(radar.state.sessions[id]?.state == .ended)
        }

        @Test func `makes no card for a session only the state file knows`() async {
            let radar = store()
            await radar.handle(ack(nextSeq: 10))
            await radar.resolveQueuedText()
            #expect(radar.state.sessions.isEmpty)
        }

        @Test func `shows no text without the state file`() async {
            let radar = store(files: FakeStateReader(tails: [transcriptTailBytes: tail(prompt, reply)]))
            await finishedTurn(radar)
            #expect(radar.state.sessions[id]?.lastAgentMessage == nil)
        }
    }
}
