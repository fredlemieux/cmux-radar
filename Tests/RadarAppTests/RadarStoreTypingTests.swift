// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCmux
import RadarCore
import RadarUI
import Testing

// Synthetic cmux frames for one session, in surface S1 unless a test moves it. No real process or cmux is touched: the
// agent check comes from `FakeStateReader`.

private let sessionID = "claude-11111111-2222-3333-4444-555555555555"

private let ack = CmuxStreamUpdate.line(#"{"type":"ack","boot_id":"b1","resume":{"gap":false,"next_seq":10}}"#)

private func hookFrame(_ hook: String, phase: String, seq: UInt64, extra: String = "", surface: String = "S1") -> CmuxStreamUpdate {
    let payload = #"{"session_id":"\#(sessionID)","hook_event_name":"\#(hook)","cwd":"/work","phase":"\#(phase)","#
        + #"\#(extra)"surface_id":"\#(surface)","workspace_id":"W1"}"#
    return .line(
        #"{"type":"event","seq":\#(seq),"name":"agent.hook.\#(hook)","occurred_at":"2026-11-24T10:00:00Z","#
            + #""workspace_id":"W1","surface_id":"\#(surface)","payload":\#(payload)}"#,
    )
}

private func permissionRequested(seq: UInt64) -> CmuxStreamUpdate {
    hookFrame("PermissionRequest", phase: "received", seq: seq, extra: #""tool_name":"Bash","_opencode_request_id":"r1","#)
}

private func stopped(seq: UInt64, surface: String = "S1") -> CmuxStreamUpdate {
    hookFrame("Stop", phase: "completed", seq: seq, surface: surface)
}

private func ended(seq: UInt64) -> CmuxStreamUpdate {
    hookFrame("SessionEnd", phase: "received", seq: seq)
}

private func prompted(seq: UInt64, surface: String) -> CmuxStreamUpdate {
    hookFrame("UserPromptSubmit", phase: "received", seq: seq, surface: surface)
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
            let (radar, transport) = await waiting(FakeStateReader(agent: [.running]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_text") == 1)
        }

        @Test func `presses Enter while the agent is still running`() async {
            let (radar, transport) = await waiting(FakeStateReader(agent: [.running]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_key") == 1)
        }

        @Test func `checks the session's own agent in the tab it types into`() async {
            let files = FakeStateReader(agent: [.running])
            let (radar, _) = await waiting(files)
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(files.checkedAgents.first == "\(sessionID) in S1")
        }

        @Test func `checks again right before Enter`() async {
            let files = FakeStateReader(agent: [.running])
            let (radar, _) = await waiting(files)
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(files.checkedAgents.count == 2)
        }

        @Test func `types nothing once the agent has exited`() async {
            let (radar, transport) = await waiting(FakeStateReader(agent: [.exited]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_text") == 0)
        }

        @Test func `types no numbered chip once the agent has exited`() async {
            let (radar, transport) = await waiting(FakeStateReader(agent: [.exited]))
            await radar.perform(.pick(1), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_text") == 0)
        }

        @Test func `types nothing when the agent now runs in another tab`() async {
            let (radar, transport) = await waiting(FakeStateReader(agent: [.otherTab]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_text") == 0)
        }

        @Test func `says the agent has exited`() async {
            let (radar, _) = await waiting(FakeStateReader(agent: [.exited]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(radar.notice == "That agent has exited, so Radar won't type into its tab. Jump to see it.")
        }

        @Test func `says it can't confirm an agent it has no record of`() async {
            let (radar, _) = await waiting(FakeStateReader(agent: [.unconfirmed]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(radar.notice == "Radar can't confirm this agent is running in its tab, so it won't type into it. Jump to answer there.")
        }

        @Test func `offers only Jump once typing is refused`() async {
            let (radar, _) = await waiting(FakeStateReader(agent: [.exited]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(radar.cards.first?.canReply == false)
        }

        @Test func `withholds Enter when the agent leaves after the text`() async {
            let (radar, transport) = await waiting(FakeStateReader(agent: [.running, .exited]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(transport.count("surface.send_key") == 0)
        }

        @Test func `says Enter was withheld`() async {
            let (radar, _) = await waiting(FakeStateReader(agent: [.running, .exited]))
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(radar.notice?.hasPrefix("The text reached the tab, but the agent left before Enter") == true)
        }

        @Test func `doesn't check the agent for a Feed answer`() async {
            let files = FakeStateReader(agent: [.exited])
            let transport = FakeTransport(replies: ["feed.list": [feedList(["r1"])]])
            let clock = Clock()
            let radar = store(transport, clock: clock, files: files)
            await radar.handle(ack)
            clock.advance(1)
            await radar.perform(.allow, on: sessionID, shown: "r1")
            #expect(files.checkedAgents.isEmpty)
        }

        @Test func `says the tab is closed when cmux has no terminal for it`() async {
            let (radar, _) = await waiting(FakeStateReader(agent: [.running]), replies: ["surface.send_text": [notATerminal]])
            await radar.perform(.reply("go"), on: sessionID, shown: nil)
            #expect(radar.notice == "That tab is closed. Jump or open cmux to find the session.")
        }
    }

    /// The session ends and resumes in another tab while the check before typing is in flight.
    @MainActor
    struct MovingDuringTheCheck {
        private func moved() async -> (RadarStore, FakeTransport) {
            let gate = Gate()
            let transport = FakeTransport(replies: ["feed.list": [feedList([]), feedList(["r1"])]])
            let clock = Clock()
            let radar = store(transport, clock: clock, files: FakeStateReader(agent: [.running], checkGate: gate))
            await radar.handle(ack)
            await radar.handle(permissionRequested(seq: 12))
            await radar.handle(stopped(seq: 13))
            clock.advance(1)
            let reply = gate.run { await radar.perform(.reply("go"), on: sessionID, shown: nil) }
            await gate.arrival()
            await radar.handle(ended(seq: 14))
            await radar.handle(prompted(seq: 15, surface: "S2"))
            await radar.handle(stopped(seq: 16, surface: "S2"))
            clock.advance(1)
            gate.open()
            await reply.value
            return (radar, transport)
        }

        @Test func `types nothing into a tab the check didn't cover`() async {
            let (_, transport) = await moved()
            #expect(transport.count("surface.send_text") == 0)
        }

        @Test func `says the session moved during the check`() async {
            let (radar, _) = await moved()
            #expect(radar.notice == "That session moved to another tab while Radar checked it, so nothing was typed. Try again.")
        }
    }
}
