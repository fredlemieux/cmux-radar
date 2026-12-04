// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCmux
import RadarCore
import Testing

// A tab closed without a SessionEnd Radar saw: the `system.tree` read that fetches titles no longer
// lists its surface. Synthetic frames: `api` runs in surface S1, `web` in S2.

private let api = SessionID("claude-11111111-2222-3333-4444-555555555555")
private let web = SessionID("claude-99999999-8888-7777-6666-555555555555")

private func prompted(seq: UInt64, session: SessionID = api) -> CmuxStreamUpdate {
    hook("UserPromptSubmit", phase: "received", seq: seq, session: session)
}

private func stopped(seq: UInt64) -> CmuxStreamUpdate {
    hook("Stop", phase: "completed", seq: seq, session: api)
}

private func hook(_ name: String, phase: String, seq: UInt64, session: SessionID) -> CmuxStreamUpdate {
    let surface = session == api ? "S1" : "S2"
    let payload = #"{"session_id":"\#(session.rawValue)","hook_event_name":"\#(name)","cwd":"/work/api","phase":"\#(phase)","#
        + #""surface_id":"\#(surface)","workspace_id":"W1"}"#
    return .line(
        #"{"type":"event","seq":\#(seq),"name":"agent.hook.\#(name)","occurred_at":"2026-11-24T10:00:00Z","#
            + #""workspace_id":"W1","surface_id":"\#(surface)","payload":\#(payload)}"#,
    )
}

private func ack(nextSeq: UInt64, boot: String) -> CmuxStreamUpdate {
    .line(#"{"type":"ack","boot_id":"\#(boot)","resume":{"gap":false,"next_seq":\#(nextSeq)}}"#)
}

/// A tree listing both surfaces.
private let both = #"{"id":"1","ok":true,"result":{"windows":[{"workspaces":[{"id":"W1","title":"Group 1","panes":[{"surfaces":["#
    + #"{"id":"S1","title":"API"},{"id":"S2","title":"Header"}]}]}]}]}}"#

private let unreadable = #"{"id":"1","ok":false,"error":{"code":"internal_error","message":"busy"}}"#

@MainActor
private func store(tree: String = both, trees: [String]? = nil, gates: [String: Gate] = [:]) -> RadarStore {
    let replies = ["system.tree": trees ?? [tree], "feed.list": [#"{"ok":true,"result":{"items":[]}}"#]]
    let files = FakeStateReader(paths: [api: "/tmp/t/api.jsonl", web: "/tmp/t/web.jsonl"])
    return RadarStore(
        client: FakeTransport(replies: replies, gates: gates),
        home: "/home/tester",
        files: files,
        textDelay: .seconds(3600),
        activateCmux: {},
    )
}

@MainActor
private func finishedTurn(_ radar: RadarStore) async {
    await radar.handle(prompted(seq: 1))
    await radar.handle(stopped(seq: 2))
    await radar.resolveQueuedText()
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
enum RadarStoreClosedTabTests {
    @MainActor
    struct WhenATabCloses {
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

        @Test func `ends only the session whose tab is gone`() async {
            let radar = store(tree: onlyWeb)
            await radar.handle(prompted(seq: 1, session: api))
            await radar.handle(prompted(seq: 2, session: web))
            await radar.resolveQueuedText()
            #expect(radar.state.sessions[web]?.state == .working)
        }

        @Test func `ignores a tree read that predates a cmux restart`() async {
            let gate = Gate()
            let radar = store(trees: [onlyWeb, both], gates: ["system.tree": gate])
            await radar.handle(ack(nextSeq: 1, boot: "b1"))
            await radar.handle(prompted(seq: 1))
            let pass = Task { await radar.resolveQueuedText() }
            await gate.arrival()
            await radar.handle(ack(nextSeq: 1, boot: "b2"))
            await radar.handle(prompted(seq: 1))
            gate.open()
            await pass.value
            #expect(radar.state.sessions[api]?.state == .working)
        }

        @Test func `brings the session back when a new prompt arrives`() async {
            let radar = store(tree: onlyWeb)
            await finishedTurn(radar)
            await radar.handle(prompted(seq: 3, session: api))
            #expect(radar.state.sessions[api]?.state == .working)
        }
    }
}
