// MUTATION-VERIFIED: n/a: Request.swift has no operators Muter mutates (0 mutants on 2026-12-01)
import Foundation
import RadarCmux
import Testing

/// The request as a JSON object, so tests compare values rather than key order.
private func object(_ line: String) -> NSDictionary? {
    (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? NSDictionary
}

enum RequestTests {
    struct Encoding {
        let line = encodeRequest(CmuxRequest(method: "feed.jump", params: ["workstream_id": .string("claude-1")]), id: "7")

        @Test func `is a single line`() {
            #expect(!line.contains("\n"))
        }

        @Test func `carries the id`() {
            #expect(object(line)?["id"] as? String == "7")
        }

        @Test func `carries the method`() {
            #expect(object(line)?["method"] as? String == "feed.jump")
        }

        @Test func `carries the params`() {
            #expect(object(line)?["params"] as? NSDictionary == ["workstream_id": "claude-1"])
        }

        @Test func `escapes a newline inside a value`() {
            let multiline = encodeRequest(CmuxRequest(method: "surface.send_text", params: ["text": .string("a\nb")]), id: "1")
            #expect(!multiline.contains("\n"))
        }

        @Test func `encodes a list of strings as an array`() {
            let request = CmuxRequest(method: "feed.question.reply", params: ["selections": .strings(["Yes", "No"])])
            let params = object(encodeRequest(request, id: "1"))?["params"] as? NSDictionary
            #expect(params?["selections"] as? [String] == ["Yes", "No"])
        }

        @Test func `encodes a boolean as a JSON boolean`() {
            let params = object(encodeRequest(feedListRequest(), id: "1"))?["params"] as? NSDictionary
            #expect(params?["pending_only"] as? NSNumber == kCFBooleanTrue)
        }
    }

    struct EventsStream {
        @Test func `asks for the events stream`() {
            #expect(eventsRequest(afterSeq: nil).method == "events.stream")
        }

        @Test func `resumes after the given position`() {
            #expect(eventsRequest(afterSeq: 41).params["after_seq"] == .number(41))
        }

        @Test func `streams live only without a position`() {
            #expect(eventsRequest(afterSeq: nil).params["after_seq"] == nil)
        }

        @Test func `filters to agent and Feed events`() {
            #expect(eventsRequest(afterSeq: nil).params["categories"] == .strings(["agent", "feed"]))
        }

        @Test func `asks for heartbeats so a dead connection is noticed`() {
            #expect(eventsRequest(afterSeq: nil).params["include_heartbeats"] == .bool(true))
        }
    }

    struct FeedList {
        @Test func `asks for feed list`() {
            #expect(feedListRequest().method == "feed.list")
        }

        @Test func `asks only for pending items`() {
            #expect(feedListRequest().params == ["pending_only": .bool(true)])
        }
    }
}
