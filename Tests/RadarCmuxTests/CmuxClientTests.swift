// MUTATION-VERIFIED: n/a: exercises the socket glue (CmuxSocket.swift), which is excluded from mutation
import Foundation
import RadarCmux
import Testing

private let ack = #"{"type":"ack","resume":{"gap":false,"next_seq":11}}"#
private let event = #"{"type":"event","seq":10,"name":"agent.hook.Stop"}"#

/// The first `count` updates of the events stream, then the stream is cancelled.
private func firstUpdates(_ count: Int, from client: CmuxClient, after seq: UInt64?) async -> [CmuxStreamUpdate] {
    var updates: [CmuxStreamUpdate] = []
    for await update in client.events(startingAfter: seq) {
        updates.append(update)
        if updates.count == count {
            break
        }
    }
    return updates
}

enum CmuxClientTests {
    struct Calling {
        @Test func `returns cmux's reply line`() async throws {
            let server = FakeCmuxServer(connections: [[#"{"id":"1","ok":true,"result":{}}"#]])
            let reply = try await CmuxClient(socketPath: server.path).call(feedListRequest())
            #expect(reply == #"{"id":"1","ok":true,"result":{}}"#)
        }

        @Test func `sends the request as one line`() async throws {
            let server = FakeCmuxServer(connections: [["{}"]])
            _ = try await CmuxClient(socketPath: server.path).call(feedListRequest())
            #expect(server.received.first?.contains(#""method":"feed.list""#) == true)
        }

        @Test func `returns the refusal line`() async throws {
            let server = FakeCmuxServer(connections: [[refusalLine]])
            let reply = try await CmuxClient(socketPath: server.path).call(feedListRequest())
            #expect(decodeReply(reply) == .refused("Access denied - only processes started inside cmux can connect"))
        }

        @Test func `throws when nothing listens`() async {
            await #expect(throws: CmuxSocketError.self) {
                try await CmuxClient(socketPath: NSTemporaryDirectory() + "radar-missing.sock").call(feedListRequest())
            }
        }
    }

    struct Streaming {
        @Test func `delivers each frame line`() async {
            let server = FakeCmuxServer(connections: [[ack, event]])
            let updates = await firstUpdates(2, from: CmuxClient(socketPath: server.path), after: nil)
            #expect(updates == [.line(ack), .line(event)])
        }

        @Test func `reports a dropped connection`() async {
            let server = FakeCmuxServer(connections: [[ack]])
            let updates = await firstUpdates(2, from: CmuxClient(socketPath: server.path), after: nil)
            #expect(updates.last == .problem(.dropped("cmux closed the event stream")))
        }

        @Test func `reports a refusal`() async {
            let server = FakeCmuxServer(connections: [[refusalLine]])
            let updates = await firstUpdates(1, from: CmuxClient(socketPath: server.path), after: nil)
            #expect(updates == [.problem(.refused("Access denied - only processes started inside cmux can connect"))])
        }

        @Test func `reports password mode's auth_required reply as a refusal`() async {
            let authRequired = #"{"id":"1","ok":false,"error":{"code":"auth_required","message":"Authentication required."}}"#
            let server = FakeCmuxServer(connections: [[authRequired]])
            let updates = await firstUpdates(1, from: CmuxClient(socketPath: server.path), after: nil)
            #expect(updates == [.problem(.refused("Authentication required."))])
        }

        @Test func `reports an error frame after events as a drop`() async {
            let slow = #"{"type":"error","ok":false,"error":{"code":"slow_consumer","message":"too slow"}}"#
            let server = FakeCmuxServer(connections: [[ack, event, slow]])
            let updates = await firstUpdates(3, from: CmuxClient(socketPath: server.path), after: nil)
            #expect(updates.last == .problem(.dropped("too slow")))
        }

        @Test func `reports a missing socket as unavailable`() async {
            let client = CmuxClient(socketPath: NSTemporaryDirectory() + "radar-missing.sock")
            let updates = await firstUpdates(1, from: client, after: nil)
            #expect(updates.first.map(isUnavailable) == true)
        }

        @Test func `resumes after the last event it delivered`() async {
            let server = FakeCmuxServer(connections: [[ack, event], [ack]])
            _ = await firstUpdates(4, from: CmuxClient(socketPath: server.path), after: 0)
            #expect(server.received.last?.contains(#""after_seq":10"#) == true)
        }
    }
}

private func isUnavailable(_ update: CmuxStreamUpdate) -> Bool {
    if case .problem(.unavailable) = update {
        return true
    }
    return false
}
