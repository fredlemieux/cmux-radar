// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
import os
@testable import RadarApp
import RadarCmux
import RadarCore
import RadarUI
import Testing

private let sessionID = "claude-11111111-2222-3333-4444-555555555555"

/// A stand-in for cmux: answers each method with a scripted line and records every call.
private final class FakeTransport: CmuxTransport {
    private let replies: OSAllocatedUnfairLock<[String: [String]]>
    private let sent = OSAllocatedUnfairLock<[CmuxRequest]>(initialState: [])

    /// `replies[method]` answers that method's calls in turn; the last one repeats.
    init(replies: [String: [String]]) {
        self.replies = OSAllocatedUnfairLock(initialState: replies)
    }

    var requests: [CmuxRequest] {
        sent.withLock(\.self)
    }

    func count(_ method: String) -> Int {
        requests.filter { $0.method == method }.count
    }

    func call(_ request: CmuxRequest) async throws -> String {
        sent.withLock { $0.append(request) }
        await Task.yield()
        return replies.withLock { replies in
            let queue = replies[request.method] ?? [#"{"ok":true,"result":{}}"#]
            replies[request.method] = queue.count > 1 ? Array(queue.dropFirst()) : queue
            return queue.first ?? ""
        }
    }

    func events(startingAfter _: UInt64?) -> AsyncStream<CmuxStreamUpdate> {
        AsyncStream { $0.finish() }
    }
}

private func ack(boot: String, nextSeq: UInt64, gap: Bool = false) -> CmuxStreamUpdate {
    .line(#"{"type":"ack","boot_id":"\#(boot)","resume":{"gap":\#(gap),"next_seq":\#(nextSeq)}}"#)
}

/// cmux's `agent.hook.PermissionRequest` frame, as the stream sends it (text redacted).
private func permissionRequested(seq: UInt64, requestID: String) -> CmuxStreamUpdate {
    let payload = #"{"session_id":"\#(sessionID)","hook_event_name":"PermissionRequest","cwd":"/work","#
        + #""tool_name":"Bash","_opencode_request_id":"\#(requestID)","phase":"received","surface_id":"S1","workspace_id":"W1"}"#
    return .line(
        #"{"type":"event","seq":\#(seq),"name":"agent.hook.PermissionRequest","occurred_at":"2026-11-24T10:00:00Z","#
            + #""workspace_id":"W1","surface_id":"S1","payload":\#(payload)}"#,
    )
}

/// A `feed.list` reply holding permission requests with these ids.
private func feedList(_ requestIDs: [String]) -> String {
    let items = requestIDs.map { id in
        #"{"kind":"permissionRequest","status":"pending","workstream_id":"\#(sessionID)","cwd":"/work","#
            + #""request_id":"\#(id)","tool_name":"Bash","tool_input":"{\"command\":\"ls\"}"}"#
    }
    return #"{"id":"1","ok":true,"result":{"items":[\#(items.joined(separator: ","))]}}"#
}

private let unreadable = #"{"id":"1","ok":false,"error":{"code":"internal_error","message":"busy"}}"#

@MainActor
private func store(_ transport: FakeTransport) -> RadarStore {
    RadarStore(client: transport, home: "/home/tester")
}

@MainActor
private func pendingRequestID(_ store: RadarStore) -> String? {
    store.state.sessions[SessionID(sessionID)]?.pending?.requestID
}

@MainActor
enum RadarStoreTests {
    @MainActor
    struct Bootstrapping {
        @Test func `opens the decisions Feed holds on the first ack`() async {
            let radar = store(FakeTransport(replies: ["feed.list": [feedList(["r1"])]]))
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            #expect(pendingRequestID(radar) == "r1")
        }

        @Test func `keeps open decisions when feed list can't be read`() async {
            let radar = store(FakeTransport(replies: ["feed.list": [feedList(["r1"]), unreadable]]))
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            await radar.handle(ack(boot: "b1", nextSeq: 20, gap: true))
            #expect(pendingRequestID(radar) == "r1")
        }

        @Test func `reads Feed again on the next ack after a failed read`() async {
            let transport = FakeTransport(replies: ["feed.list": [unreadable, feedList([])]])
            let radar = store(transport)
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            await radar.handle(ack(boot: "b1", nextSeq: 11))
            #expect(transport.count("feed.list") == 2)
        }
    }

    @MainActor
    struct Restarts {
        @Test func `starts over when the boot id changes`() async {
            let radar = store(FakeTransport(replies: ["feed.list": [feedList(["r1"]), feedList([])]]))
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            await radar.handle(ack(boot: "b2", nextSeq: 1))
            #expect(radar.state.sessions.isEmpty)
        }

        @Test func `reads Feed again after a restart`() async {
            let transport = FakeTransport(replies: ["feed.list": [feedList(["r1"]), feedList(["r9"])]])
            let radar = store(transport)
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            await radar.handle(ack(boot: "b2", nextSeq: 1))
            #expect(pendingRequestID(radar) == "r9")
        }

        @Test func `retries Feed after a restart whose read failed`() async {
            let transport = FakeTransport(replies: ["feed.list": [feedList([]), unreadable, feedList([])]])
            let radar = store(transport)
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            await radar.handle(ack(boot: "b2", nextSeq: 1))
            await radar.handle(ack(boot: "b2", nextSeq: 2))
            #expect(transport.count("feed.list") == 3)
        }
    }

    @MainActor
    struct Lookups {
        @Test func `skips a replayed request the bootstrap read already covered`() async {
            let transport = FakeTransport(replies: ["feed.list": [feedList(["r1"])]])
            let radar = store(transport)
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            await radar.handle(permissionRequested(seq: 5, requestID: "r0"))
            #expect(transport.count("feed.list") == 1)
        }

        @Test func `looks up a request newer than the bootstrap read`() async {
            let transport = FakeTransport(replies: ["feed.list": [feedList([]), feedList(["r2"])]])
            let radar = store(transport)
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            await radar.handle(permissionRequested(seq: 12, requestID: "r2"))
            #expect(pendingRequestID(radar) == "r2")
        }
    }

    @MainActor
    struct Answering {
        /// A store whose session holds permission `r1`, and the card on screen that shows it.
        private struct Shown {
            let radar: RadarStore
            let transport: FakeTransport
            let card: String
        }

        private func shown() async -> Shown {
            let transport = FakeTransport(replies: ["feed.list": [feedList(["r1"])]])
            let radar = store(transport)
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            return Shown(radar: radar, transport: transport, card: radar.cards.first?.id ?? "")
        }

        @Test func `allows the request the card showed`() async {
            let shown = await shown()
            await shown.radar.perform(.allow, on: shown.card)
            #expect(shown.transport.count("feed.permission.reply") == 1)
        }

        @Test func `sends nothing when another request replaced the one shown`() async {
            let transport = FakeTransport(replies: ["feed.list": [feedList(["r1"]), feedList(["r2"])]])
            let radar = store(transport)
            await radar.handle(ack(boot: "b1", nextSeq: 10))
            let card = radar.cards.first?.id ?? ""
            await radar.handle(permissionRequested(seq: 12, requestID: "r2"))
            await radar.perform(.allow, on: card)
            #expect(transport.count("feed.permission.reply") == 0)
        }

        @Test func `sends a double tap once`() async {
            let shown = await shown()
            async let first: Void = shown.radar.perform(.allow, on: shown.card)
            async let second: Void = shown.radar.perform(.allow, on: shown.card)
            _ = await (first, second)
            #expect(shown.transport.count("feed.permission.reply") == 1)
        }

        @Test func `answers again once the last answer has gone`() async {
            let shown = await shown()
            await shown.radar.perform(.allow, on: shown.card)
            await shown.radar.perform(.deny, on: shown.card)
            #expect(shown.transport.count("feed.permission.reply") == 2)
        }
    }
}
