// MUTATION-VERIFIED: see FrameDecoderTests.swift (same subject, FrameDecoder.swift; counted once there)
import Foundation
import PropertyBased
@testable import RadarCmux
import RadarCore
import Testing

enum FrameEnvelopeTests {
    /// A workstream event puts the same workspace and surface on the frame and the payload, so these
    /// differ only in hand-made frames: they pin the decoder's precedence, not a cmux shape.
    struct SessionContextFields {
        private func preToolUse(frameWorkspace: String?, frameSurface: String?, payload: [String: Any?]) -> CmuxSignal {
            decodeFrame(eventFrame("agent.hook.PreToolUse", workspace: frameWorkspace, surface: frameSurface, payload: payload))
        }

        @Test func `the payload surface wins over the frame surface`() {
            let signal = preToolUse(
                frameWorkspace: workspaceID,
                frameSurface: frameSurfaceID,
                payload: hookPayload("PreToolUse", phase: "received"),
            )
            #expect(signal == .event(.toolStarted(fixtureContext, stamp: fixtureStamp)))
        }

        @Test func `the payload workspace wins over the frame workspace`() {
            let signal = preToolUse(
                frameWorkspace: frameWorkspaceID,
                frameSurface: surfaceID,
                payload: hookPayload("PreToolUse", phase: "received"),
            )
            #expect(signal == .event(.toolStarted(fixtureContext, stamp: fixtureStamp)))
        }

        @Test func `the frame surface fills a null payload surface`() {
            let payload = hookPayload("PreToolUse", phase: "received", surface: nil)
            let expected = SessionContext(id: SessionID(sessionID), cwd: cwd, workspaceID: workspaceID, surfaceID: frameSurfaceID)
            #expect(preToolUse(frameWorkspace: workspaceID, frameSurface: frameSurfaceID, payload: payload) == .event(.toolStarted(
                expected,
                stamp: fixtureStamp,
            )))
        }

        @Test func `the frame workspace fills a missing payload workspace`() {
            var payload = hookPayload("PreToolUse", phase: "received")
            payload["workspace_id"] = nil as String?
            let expected = SessionContext(id: SessionID(sessionID), cwd: cwd, workspaceID: frameWorkspaceID, surfaceID: surfaceID)
            #expect(preToolUse(frameWorkspace: frameWorkspaceID, frameSurface: surfaceID, payload: payload) == .event(.toolStarted(
                expected,
                stamp: fixtureStamp,
            )))
        }

        @Test func `a null surface on both stays unknown`() {
            let expected = SessionContext(id: SessionID(sessionID), cwd: cwd, workspaceID: workspaceID, surfaceID: nil)
            #expect(decodeFrame(hookFrame("PreToolUse", phase: "received", surface: nil)) == .event(.toolStarted(
                expected,
                stamp: fixtureStamp,
            )))
        }

        @Test func `a hook without a session id is ignored`() {
            var payload = hookPayload("PreToolUse", phase: "received")
            payload["session_id"] = nil as String?
            #expect(decodeFrame(eventFrame("agent.hook.PreToolUse", payload: payload)) == .ignored)
        }

        /// cmux publishes a hook without a cwd as `"cwd": null`; the reducer keeps the session's own.
        @Test func `a null working directory decodes as empty`() {
            var payload = hookPayload("Stop", phase: "completed", result: acknowledged())
            payload["cwd"] = nil as String?
            let expected = SessionContext(id: SessionID(sessionID), cwd: "", workspaceID: workspaceID, surfaceID: surfaceID)
            #expect(decodeFrame(eventFrame("agent.hook.Stop", payload: payload)) == .event(.stopped(expected, stamp: fixtureStamp)))
        }

        @Test func `a missing working directory decodes as empty`() {
            var payload = hookPayload("SessionEnd", phase: "received")
            payload.removeValue(forKey: "cwd")
            #expect(decodeFrame(eventFrame("agent.hook.SessionEnd", payload: payload)) == .event(.sessionEnded(
                SessionID(sessionID),
                stamp: fixtureStamp,
            )))
        }
    }

    struct Stamps {
        @Test func `whole-second times decode`() {
            let frame = eventFrame(
                "agent.hook.PreToolUse",
                occurredAt: "2026-11-24T10:00:00Z",
                payload: hookPayload("PreToolUse", phase: "received"),
            )
            let expected = Stamp(seq: 42, time: occurred.addingTimeInterval(-0.25))
            #expect(decodeFrame(frame) == .event(.toolStarted(fixtureContext, stamp: expected)))
        }

        @Test func `an unreadable time is ignored`() {
            let frame = eventFrame("agent.hook.PreToolUse", occurredAt: "yesterday", payload: hookPayload("PreToolUse", phase: "received"))
            #expect(decodeFrame(frame) == .ignored)
        }

        @Test func `an event without a sequence number is ignored`() {
            var frame = hookPayload("PreToolUse", phase: "received")
            frame = ["type": "event", "name": "agent.hook.PreToolUse", "occurred_at": "2026-11-24T10:00:00Z", "payload": frame]
            #expect(decodeFrame(json(frame)) == .ignored)
        }
    }

    struct Ack {
        @Test func `reports a gap`() {
            #expect(decodeFrame(ackFrame(gap: true, nextSeq: 100)) == .resumed(gap: true, nextSeq: 100, bootID: bootID))
        }

        @Test func `reports a clean resume`() {
            #expect(decodeFrame(ackFrame(gap: false, nextSeq: 100)) == .resumed(gap: false, nextSeq: 100, bootID: bootID))
        }

        /// cmux restarts `seq` at 1 under a new boot id and only flags a gap from the seq bounds,
        /// so the caller compares boot ids to spot a restart.
        @Test func `reports the cmux boot it belongs to`() {
            let other = "0F221057-0000-0000-0000-00000000B008"
            #expect(decodeFrame(ackFrame(gap: false, nextSeq: 100, boot: other)) == .resumed(gap: false, nextSeq: 100, bootID: other))
        }

        @Test func `without a next sequence is ignored`() {
            #expect(decodeFrame(ackFrame(gap: true, nextSeq: nil)) == .ignored)
        }

        @Test func `without a gap flag is a clean resume`() {
            #expect(decodeFrame(json(["type": "ack", "resume": ["next_seq": 7] as [String: Any?]])) == .resumed(
                gap: false,
                nextSeq: 7,
                bootID: nil,
            ))
        }
    }

    struct Malformed {
        @Test func `a heartbeat is ignored`() {
            #expect(decodeFrame(heartbeatFrame) == .ignored)
        }

        @Test func `a frame without a type is ignored`() {
            #expect(decodeFrame(json(["seq": 3, "name": "agent.hook.Stop"])) == .ignored)
        }

        @Test func `text that isn't JSON is ignored`() {
            #expect(decodeFrame("not json") == .ignored)
        }

        @Test func `any line decodes without crashing`() async {
            await propertyCheck(input: Gen<Character>.ascii.string(of: 0 ... 200)) { line in
                #expect(decodeFrame(line) == .ignored)
            }
        }
    }
}
