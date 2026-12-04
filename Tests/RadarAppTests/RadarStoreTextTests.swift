// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCmux
import RadarCore
import RadarUI
import Testing

// Synthetic cmux frames and transcript contents, built to the shapes the RadarCmux tests pin.

private let api = SessionID("claude-11111111-2222-3333-4444-555555555555")
private let web = SessionID("claude-99999999-8888-7777-6666-555555555555")
private let apiPath = "/tmp/t/api.jsonl"
private let webPath = "/tmp/t/web.jsonl"
private let bothPaths = [api: apiPath, web: webPath]

/// Each session runs in its own surface: `api` in S1, `web` in S2.
private func hookFrame(_ hook: String, phase: String, seq: UInt64, session: SessionID = api) -> CmuxStreamUpdate {
    let surface = session == api ? "S1" : "S2"
    let payload = #"{"session_id":"\#(session.rawValue)","hook_event_name":"\#(hook)","cwd":"/work/api","phase":"\#(phase)","#
        + #""surface_id":"\#(surface)","workspace_id":"W1"}"#
    return .line(
        #"{"type":"event","seq":\#(seq),"name":"agent.hook.\#(hook)","occurred_at":"2026-11-24T10:00:00Z","#
            + #""workspace_id":"W1","surface_id":"\#(surface)","payload":\#(payload)}"#,
    )
}

private func prompted(seq: UInt64, session: SessionID = api) -> CmuxStreamUpdate {
    hookFrame("UserPromptSubmit", phase: "received", seq: seq, session: session)
}

private func stopped(seq: UInt64, session: SessionID = api) -> CmuxStreamUpdate {
    hookFrame("Stop", phase: "completed", seq: seq, session: session)
}

private func ended(seq: UInt64) -> CmuxStreamUpdate {
    hookFrame("SessionEnd", phase: "received", seq: seq)
}

private func ack(nextSeq: UInt64, gap: Bool = false) -> CmuxStreamUpdate {
    .line(#"{"type":"ack","boot_id":"b1","resume":{"gap":\#(gap),"next_seq":\#(nextSeq)}}"#)
}

private func said(_ prompt: String, _ reply: String?) -> TranscriptText {
    TranscriptText(lastUserMessage: prompt, lastAgentMessage: reply)
}

private let apiText = said("Fix the login bug.", "Fixed.\n\n1. Ship\n2. Wait")
private let webText = said("Restyle the header.", "Restyled.")

private func tree(_ apiTitle: String) -> String {
    #"{"id":"1","ok":true,"result":{"windows":[{"workspaces":[{"id":"W1","title":"Group 1","panes":[{"surfaces":["#
        + #"{"id":"S1","title":"\#(apiTitle)"},{"id":"S2","title":"Header"}]}]}]}]}}"#
}

private let unreadable = #"{"id":"1","ok":false,"error":{"code":"internal_error","message":"busy"}}"#

private func reader(gate: Gate? = nil, api apiTexts: [TranscriptText] = [apiText]) -> FakeStateReader {
    FakeStateReader(paths: bothPaths, transcripts: [apiPath: apiTexts, webPath: [webText]], gate: gate)
}

@MainActor
private func store(files: FakeStateReader = reader(), tree treeReply: String = tree("✳ Fix the login bug")) -> RadarStore {
    let transport = FakeTransport(replies: ["system.tree": [treeReply], "feed.list": [#"{"ok":true,"result":{"items":[]}}"#]])
    return RadarStore(client: transport, home: "/home/tester", files: files, textDelay: .seconds(3600), activateCmux: {})
}

@MainActor
private func finishedTurn(_ radar: RadarStore) async {
    await radar.handle(prompted(seq: 1))
    await radar.handle(stopped(seq: 2))
    await radar.resolveQueuedText()
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
enum RadarStoreTextTests {
    @MainActor
    struct AfterATurnEnds {
        @Test func `shows the agent's last message`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.state.sessions[api]?.lastAgentMessage == "Fixed.\n\n1. Ship\n2. Wait")
        }

        @Test func `shows the user's last prompt`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.state.sessions[api]?.lastUserMessage == "Fix the login bug.")
        }

        @Test func `titles the session after its cmux tab`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.state.sessions[api]?.title == "Fix the login bug")
        }

        @Test func `fills the card's reply chips`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.cards.first?.replies.count == 2)
        }

        @Test func `keeps the folder name when cmux can't list its tabs`() async {
            let radar = store(tree: unreadable)
            await finishedTurn(radar)
            #expect(radar.state.sessions[api]?.title == "api")
        }
    }

    @MainActor
    struct TwoSessions {
        private func both(_ files: FakeStateReader = reader()) async -> RadarStore {
            let radar = store(files: files)
            await radar.handle(prompted(seq: 1, session: api))
            await radar.handle(prompted(seq: 2, session: web))
            await radar.resolveQueuedText()
            return radar
        }

        @Test func `shows each session its own transcript's reply`() async {
            let radar = await both()
            #expect(radar.state.sessions[web]?.lastAgentMessage == "Restyled.")
        }

        @Test func `shows each session its own prompt`() async {
            let radar = await both()
            #expect(radar.state.sessions[web]?.lastUserMessage == "Restyle the header.")
        }

        @Test func `reads each session's own transcript`() async {
            let files = reader()
            _ = await both(files)
            #expect(Set(files.transcriptReads) == [apiPath, webPath])
        }

        @Test func `titles each session after its own surface`() async {
            let radar = await both()
            #expect(radar.state.sessions[web]?.title == "Header")
        }

        @Test func `reads only the session whose turn ended`() async {
            let files = reader()
            let radar = await both(files)
            await radar.handle(stopped(seq: 3, session: web))
            await radar.resolveQueuedText()
            #expect(files.transcriptReads.dropFirst(2) == [webPath])
        }
    }

    @MainActor
    struct ReadingCheaply {
        @Test func `reads nothing before a session appears`() async {
            let files = reader()
            let radar = store(files: files)
            await radar.handle(ack(nextSeq: 10))
            await radar.resolveQueuedText()
            #expect(files.transcriptReads.isEmpty)
        }

        @Test func `reads a session once for a burst of events`() async {
            let files = reader()
            let radar = store(files: files)
            await radar.handle(prompted(seq: 1))
            await radar.handle(stopped(seq: 2))
            await radar.handle(prompted(seq: 3))
            await radar.handle(stopped(seq: 4))
            await radar.resolveQueuedText()
            #expect(files.transcriptReads == [apiPath])
        }

        @Test func `reads every live session again after a resume gap`() async {
            let files = reader()
            let radar = store(files: files)
            await radar.handle(ack(nextSeq: 1))
            await finishedTurn(radar)
            await radar.handle(ack(nextSeq: 20, gap: true))
            await radar.resolveQueuedText()
            #expect(files.transcriptReads.count == 2)
        }

        @Test func `doesn't re-read a session the state file lacks after a resume gap`() async {
            let files = FakeStateReader(paths: [web: webPath])
            let radar = store(files: files)
            await radar.handle(ack(nextSeq: 1))
            await finishedTurn(radar)
            await radar.handle(ack(nextSeq: 20, gap: true))
            await radar.resolveQueuedText()
            #expect(files.stateFileReads == 1)
        }
    }

    @MainActor
    struct EdgeRules {
        @Test func `reads nothing for a session that ended before the read`() async {
            let files = reader()
            let radar = store(files: files)
            await radar.handle(prompted(seq: 1))
            await radar.handle(ended(seq: 2))
            await radar.resolveQueuedText()
            #expect(files.transcriptReads.isEmpty)
        }

        @Test func `never revives an ended session`() async {
            let radar = store()
            await radar.handle(prompted(seq: 1))
            await radar.handle(ended(seq: 2))
            await radar.resolveQueuedText()
            #expect(radar.state.sessions[api]?.state == .ended)
        }

        @Test func `doesn't change the text of a session that ended during its read`() async {
            let gate = Gate()
            let radar = store(files: reader(gate: gate))
            await radar.handle(prompted(seq: 1))
            async let pass: Void = radar.resolveQueuedText()
            await gate.arrival()
            await radar.handle(ended(seq: 2))
            gate.open()
            await pass
            #expect(radar.state.sessions[api]?.lastAgentMessage == nil)
        }

        @Test func `never lets an older read replace a newer one`() async {
            let gate = Gate()
            let radar = store(files: reader(gate: gate, api: [said("Old.", "Old reply."), said("New.", "New reply.")]))
            await radar.handle(prompted(seq: 1))
            async let pass: Void = radar.resolveQueuedText()
            await gate.arrival()
            await radar.handle(stopped(seq: 2))
            await radar.resolveQueuedText()
            gate.open()
            await pass
            #expect(radar.state.sessions[api]?.lastAgentMessage == "New reply.")
        }

        @Test func `makes no card for a session only the state file knows`() async {
            let radar = store()
            await radar.handle(ack(nextSeq: 10))
            await radar.resolveQueuedText()
            #expect(radar.state.sessions.isEmpty)
        }

        @Test func `shows no text without the state file`() async {
            let radar = store(files: FakeStateReader(paths: nil, transcripts: [apiPath: [apiText]]))
            await finishedTurn(radar)
            #expect(radar.state.sessions[api]?.lastAgentMessage == nil)
        }
    }

    /// A tab closed without a SessionEnd Radar saw: the tree no longer lists its surface.
    @MainActor
    struct ClosedTabs {
        private let onlyWeb = #"{"id":"1","ok":true,"result":{"windows":[{"workspaces":[{"id":"W1","title":"Group 1","#
            + #""panes":[{"surfaces":[{"id":"S2","title":"Header"}]}]}]}]}}"#

        @Test func `ends a session whose tab is no longer in the tree`() async {
            let radar = store(tree: onlyWeb)
            await finishedTurn(radar)
            #expect(radar.state.sessions[api]?.state == .ended)
        }

        @Test func `hides its card`() async {
            let radar = store(tree: onlyWeb)
            await finishedTurn(radar)
            #expect(radar.cards.isEmpty)
        }

        @Test func `keeps a session whose tab is in the tree`() async {
            let radar = store()
            await finishedTurn(radar)
            #expect(radar.state.sessions[api]?.state == .waiting)
        }

        @Test func `keeps every session when cmux can't list its tabs`() async {
            let radar = store(tree: unreadable)
            await finishedTurn(radar)
            #expect(radar.state.sessions[api]?.state == .waiting)
        }

        @Test func `brings the session back when a new prompt arrives`() async {
            let radar = store(tree: onlyWeb)
            await finishedTurn(radar)
            await radar.handle(prompted(seq: 3, session: api))
            #expect(radar.state.sessions[api]?.state == .working)
        }
    }
}
