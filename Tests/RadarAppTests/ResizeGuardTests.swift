// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCmux
import RadarCore
import RadarUI
import Testing

private let start = Date(timeIntervalSince1970: 1_795_514_400)
private let later = start.addingTimeInterval(5)
private let lower = "claude-11111111-2222-3333-4444-555555555555"
private let upper = "claude-0"

enum ResizeGuardTests {
    struct NoteResize {
        private let moved = noteResize(of: "b", in: ["a", "b", "c"], movedAt: ["a": start], now: later)

        @Test func `moves the resized card`() {
            #expect(moved["b"] == later)
        }

        @Test func `moves every card below it`() {
            #expect(moved["c"] == later)
        }

        @Test func `leaves the cards above it`() {
            #expect(moved["a"] == start)
        }

        @Test func `moves nothing for a card not in the list`() {
            #expect(noteResize(of: "x", in: ["a"], movedAt: [:], now: later).isEmpty)
        }
    }

    @MainActor
    struct InTheStore {
        /// A store with two permission cards, `upper` above `lower`, both settled and armed.
        private struct Settled {
            let radar: RadarStore
            let transport: FakeTransport
            let clock: Clock
        }

        private func settled() async -> Settled {
            let held = [(upper, "r0"), (lower, "r1")].map { session, id in
                #"{"kind":"permissionRequest","status":"pending","workstream_id":"\#(session)","cwd":"/work","#
                    + #""request_id":"\#(id)","tool_name":"Bash","tool_input":"{\"command\":\"ls\"}"}"#
            }
            let list = #"{"id":"1","ok":true,"result":{"items":[\#(held.joined(separator: ","))]}}"#
            let transport = FakeTransport(replies: ["feed.list": [list]])
            let clock = Clock()
            let radar = RadarStore(
                client: transport,
                home: "/home/tester",
                files: FakeStateReader(),
                textDelay: .seconds(3600),
                activateCmux: {},
                clock: { clock.now },
            )
            await radar.handle(.line(#"{"type":"ack","boot_id":"b1","resume":{"gap":false,"next_seq":10}}"#))
            clock.advance(1)
            return Settled(radar: radar, transport: transport, clock: clock)
        }

        @Test func `answers a settled card`() async {
            let setup = await settled()
            let (radar, transport) = (setup.radar, setup.transport)
            await radar.perform(.allow, on: lower, shown: "r1")
            #expect(transport.count("feed.permission.reply") == 1)
        }

        @Test func `refuses a card below one that was just collapsed`() async {
            let setup = await settled()
            let (radar, transport) = (setup.radar, setup.transport)
            radar.noteResized(upper)
            await radar.perform(.allow, on: lower, shown: "r1")
            #expect(transport.count("feed.permission.reply") == 0)
        }

        @Test func `refuses the card that was just collapsed`() async {
            let setup = await settled()
            let (radar, transport) = (setup.radar, setup.transport)
            radar.noteResized(lower)
            await radar.perform(.allow, on: lower, shown: "r1")
            #expect(transport.count("feed.permission.reply") == 0)
        }

        @Test func `answers a card above one that was just collapsed`() async {
            let setup = await settled()
            let (radar, transport) = (setup.radar, setup.transport)
            radar.noteResized(lower)
            await radar.perform(.allow, on: upper, shown: "r0")
            #expect(transport.count("feed.permission.reply") == 1)
        }

        @Test func `answers once the moved card has settled`() async {
            let setup = await settled()
            let (radar, transport, clock) = (setup.radar, setup.transport, setup.clock)
            radar.noteResized(upper)
            clock.advance(1)
            await radar.perform(.allow, on: lower, shown: "r1")
            #expect(transport.count("feed.permission.reply") == 1)
        }

        @Test func `reports a resize through the card actions`() async {
            let setup = await settled()
            let (radar, transport) = (setup.radar, setup.transport)
            radar.actions.resized(upper)
            await radar.perform(.allow, on: lower, shown: "r1")
            #expect(transport.count("feed.permission.reply") == 0)
        }
    }
}

/// The store's clock, moved by hand.
@MainActor
private final class Clock {
    var now = start

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}
