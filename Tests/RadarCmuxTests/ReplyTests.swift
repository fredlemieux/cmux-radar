// MUTATION-VERIFIED: killed 4/4 mutants on 2026-12-01 (Reply.swift)
import Foundation
import RadarCmux
import RadarCore
import Testing

/// cmux 0.64.22's plain-text refusal in its default `cmuxOnly` socket mode.
let refusalLine = "ERROR: Access denied - only processes started inside cmux can connect"

enum ReplyTests {
    struct Decoding {
        @Test func `reads ok as success`() {
            #expect(decodeReply(#"{"id":"1","ok":true,"result":{"delivered":true}}"#) == .success)
        }

        @Test func `reads a plain-text error as a refusal`() {
            #expect(decodeReply(refusalLine) == .refused("Access denied - only processes started inside cmux can connect"))
        }

        @Test func `reads password mode's auth_required as a refusal`() {
            let line = #"{"id":"1","ok":false,"error":{"code":"auth_required","message":"Authentication required."}}"#
            #expect(decodeReply(line) == .refused("Authentication required."))
        }

        @Test func `reads any other error as a failure with cmux's code`() {
            let line = #"{"id":"1","ok":false,"error":{"code":"invalid_params","message":"feed.jump requires workstream_id"}}"#
            #expect(decodeReply(line) == .failed(code: "invalid_params", message: "feed.jump requires workstream_id"))
        }

        @Test func `reads an error without details as a generic failure`() {
            #expect(decodeReply(#"{"ok":false}"#) == .failed(code: "error", message: "cmux reported an error"))
        }

        @Test func `reads text that isn't JSON as an invalid response`() {
            #expect(decodeReply("PONG") == .failed(code: "invalid_response", message: "PONG"))
        }
    }

    struct FeedListReply {
        @Test func `decodes the decisions in the result`() {
            let item = #"{"kind":"permissionRequest","status":"pending","workstream_id":"claude-1","cwd":"/work","request_id":"r1"}"#
            let decisions = decodeFeedListReply(#"{"id":"1","ok":true,"result":{"items":[\#(item)]}}"#)
            #expect(decisions?.map(\.decision.requestID) == ["r1"])
        }

        @Test func `is empty when Feed holds nothing`() {
            #expect(decodeFeedListReply(#"{"id":"1","ok":true,"result":{"items":[]}}"#) == [])
        }

        @Test func `is nil for a result that isn't a Feed list`() {
            #expect(decodeFeedListReply(#"{"id":"1","ok":true,"result":{}}"#) == nil)
        }

        @Test func `is nil for a failed call that still carries a result`() {
            #expect(decodeFeedListReply(#"{"id":"1","ok":false,"result":{"items":[]}}"#) == nil)
        }

        @Test func `is nil for a refusal`() {
            #expect(decodeFeedListReply(refusalLine) == nil)
        }

        @Test func `is nil for an error`() {
            #expect(decodeFeedListReply(#"{"id":"1","ok":false,"error":{"code":"x","message":"y"}}"#) == nil)
        }
    }

    struct StreamLines {
        @Test func `passes an event frame through`() {
            let line = #"{"type":"event","seq":3}"#
            #expect(classifyStreamLine(line) == .frame(line))
        }

        @Test func `reads a plain-text error as a refusal`() {
            #expect(classifyStreamLine(refusalLine) == .refused("Access denied - only processes started inside cmux can connect"))
        }

        @Test func `reads password mode's auth_required reply as a refusal`() {
            let line = #"{"id":"1","ok":false,"error":{"code":"auth_required","message":"Authentication required."}}"#
            #expect(classifyStreamLine(line) == .refused("Authentication required."))
        }

        @Test func `reads any other error reply as a failure`() {
            let line = #"{"id":"1","ok":false,"error":{"code":"invalid_request","message":"bad"}}"#
            #expect(classifyStreamLine(line) == .failed("bad"))
        }

        @Test func `passes a heartbeat through`() {
            let line = #"{"type":"heartbeat","latest_seq":4}"#
            #expect(classifyStreamLine(line) == .frame(line))
        }

        @Test func `reads an error frame as a failure`() {
            let line = #"{"type":"error","ok":false,"error":{"code":"slow_consumer","message":"too slow"}}"#
            #expect(classifyStreamLine(line) == .failed("too slow"))
        }
    }

    struct FrameSeq {
        @Test func `reads an event's position`() {
            #expect(frameSeq(#"{"type":"event","seq":42}"#) == 42)
        }

        @Test func `ignores an ack`() {
            #expect(frameSeq(#"{"type":"ack","seq":42}"#) == nil)
        }

        @Test func `ignores a line that isn't JSON`() {
            #expect(frameSeq("ERROR: no") == nil)
        }
    }

    struct Reconnecting {
        @Test func `waits a second after the first failure`() {
            #expect(reconnectDelay(attempt: 0) == 1)
        }

        @Test func `doubles the wait per failed attempt`() {
            #expect(reconnectDelay(attempt: 2) == 4)
        }

        @Test func `waits at most eight seconds`() {
            #expect(reconnectDelay(attempt: 30) == 8)
        }

        @Test func `treats a negative attempt as the first`() {
            #expect(reconnectDelay(attempt: -1) == 1)
        }
    }
}
