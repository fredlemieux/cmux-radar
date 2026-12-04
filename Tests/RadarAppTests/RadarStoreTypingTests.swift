// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCmux
import RadarCore
import RadarUI
import Testing

// Synthetic cmux frames for one session in surface S1. No real process or cmux is touched: the
// agent check comes from `FakeStateReader`.

private let sessionID = "claude-11111111-2222-3333-4444-555555555555"

private let ack = CmuxStreamUpdate.line(#"{"type":"ack","boot_id":"b1","resume":{"gap":false,"next_seq":10}}"#)

private func hookFrame(_ hook: String, phase: String, seq: UInt64, extra: String = "") -> CmuxStreamUpdate {
    let payload = #"{"session_id":"\#(sessionID)","hook_event_name":"\#(hook)","cwd":"/work","phase":"\#(phase)","#
        + #"\#(extra)"surface_id":"S1","workspace_id":"W1"}"#
    return .line(
        #"{"type":"event","seq":\#(seq),"name":"agent.hook.\#(hook)","occurred_at":"2026-11-24T10:00:00Z","#
            + #""workspace_id":"W1","surface_id":"S1","payload":\#(payload)}"#,
    )
}

private func permissionRequested(seq: UInt64) -> CmuxStreamUpdate {
    hookFrame("PermissionRequest", phase: "received", seq: seq, extra: #""tool_name":"Bash","_opencode_request_id":"r1","#)
}

private func stopped(seq: UInt64) -> CmuxStreamUpdate {
    hookFrame("Stop", phase: "completed", seq: seq)
}

/// A `feed.list` reply holding permission requests with these ids.
private func feedList(_ requestIDs: [String]) -> String {
    let items = requestIDs.map { id in
        #"{"kind":"permissionRequest","status":"pending","workstream_id":"\#(sessionID)","cwd":"/work","#
            + #""request_id":"\#(id)","tool_name":"Bash","tool_input":"{\"command\":\"ls\"}"}"#
    }
    return #"{"id":"1","ok":true,"result":{"items":[\#(items.joined(separator: ","))]}}"#
}

/// The store's clock, moved by hand.
@MainActor
private final class Clock {
    var now = Date(timeIntervalSince1970: 1_795_514_400)

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

@MainActor
private func store(_ transport: FakeTransport, clock: Clock, files: FakeStateReader) -> RadarStore {
    RadarStore(
        client: transport,
        home: "/home/tester",
        files: files,
        textDelay: .seconds(3600),
        activateCmux: {},
        clock: { clock.now },
    )
}

@MainActor
enum RadarStoreTypingTests {
    /// Replies type into the tab, so they go out only while the agent that owns it is running.
    @MainActor
    struct Typing {
        /// A store whose session is waiting between turns in surface S1, settled on screen.
        private func waiting(_ files: FakeStateReader, replies: [String: [String]] = [:]) async -> (RadarStore, FakeTransport) {
            let transport = FakeTransport(replies: replies.merging(["feed.list": [feedList([]), feedList(["r1"])]]) { mine, _ in mine })
            let clock = Clock()
            let radar = store(transport, clock: clock, files: files)
            await radar.handle(ack)
            await radar.handle(permissionRequested(seq: 12))
            await radar.handle(stopped(seq: 13))
            clock.advance(1)
            return (radar, transport)
        }

        private let notATerminal = #"{"id":"1","ok":false,"error":{"code":"invalid_params","message":"Surface is not a terminal"}}"#

        @Test func `types the reply while the agent is running`() async {
            let (radar, transport) = await waiting(FakeStateReader(agentRunning: true))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_text") == 1)
        }

        @Test func `checks the session's own agent before typing`() async {
            let files = FakeStateReader(agentRunning: true)
            let (radar, _) = await waiting(files)
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(files.checkedAgents == [SessionID(sessionID)])
        }

        @Test func `types nothing once the agent has exited`() async {
            let (radar, transport) = await waiting(FakeStateReader(agentRunning: false))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_text") == 0)
        }

        @Test func `types no numbered chip once the agent has exited`() async {
            let (radar, transport) = await waiting(FakeStateReader(agentRunning: false))
            await radar.perform(.pick(1), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_text") == 0)
        }

        @Test func `says the agent has exited`() async {
            let (radar, _) = await waiting(FakeStateReader(agentRunning: false))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(radar.notice == "That agent has exited, so Radar won't type into its tab. Jump to see it.")
        }

        @Test func `offers only Jump once the agent has exited`() async {
            let (radar, _) = await waiting(FakeStateReader(agentRunning: false))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(radar.cards.first?.canReply == false)
        }

        @Test func `doesn't check the agent for a Feed answer`() async {
            let files = FakeStateReader(agentRunning: false)
            let transport = FakeTransport(replies: ["feed.list": [feedList(["r1"])]])
            let clock = Clock()
            let radar = store(transport, clock: clock, files: files)
            await radar.handle(ack)
            clock.advance(1)
            await radar.perform(.allow, on: sessionID, shown: "r1")
            #expect(files.checkedAgents.isEmpty)
        }

        @Test func `says the tab is closed when cmux has no terminal for it`() async {
            let (radar, _) = await waiting(FakeStateReader(agentRunning: true), replies: ["surface.send_text": [notATerminal]])
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(radar.notice == "That tab is closed. Jump or open cmux to find the session.")
        }
    }
}
