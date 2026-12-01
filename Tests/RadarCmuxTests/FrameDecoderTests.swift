// MUTATION-VERIFIED: killed 9/9 mutants on 2026-12-01 (FrameDecoder.swift, with FrameEnvelopeTests; few mutants, so the source-shaped fixtures carry the weight)
import Foundation
@testable import RadarCmux
import RadarCore
import Testing

enum FrameDecoderTests {
    struct UserPromptSubmit {
        @Test func `received becomes prompt submitted`() {
            #expect(decodeFrame(hookFrame("UserPromptSubmit", phase: "received")) == .event(.promptSubmitted(
                fixtureContext,
                stamp: fixtureStamp,
            )))
        }

        @Test func `completed is ignored`() {
            #expect(decodeFrame(hookFrame("UserPromptSubmit", phase: "completed")) == .ignored)
        }
    }

    struct PreToolUse {
        @Test func `received becomes tool started`() {
            #expect(decodeFrame(hookFrame("PreToolUse", phase: "received")) == .event(.toolStarted(fixtureContext, stamp: fixtureStamp)))
        }

        @Test func `completed is ignored`() {
            #expect(decodeFrame(hookFrame("PreToolUse", phase: "completed")) == .ignored)
        }
    }

    struct Stop {
        @Test func `completed becomes stopped`() {
            #expect(decodeFrame(hookFrame("Stop", phase: "completed")) == .event(.stopped(fixtureContext, stamp: fixtureStamp)))
        }

        @Test func `received is ignored`() {
            #expect(decodeFrame(hookFrame("Stop", phase: "received")) == .ignored)
        }
    }

    struct SessionEnd {
        @Test func `received becomes session ended`() {
            #expect(decodeFrame(hookFrame("SessionEnd", phase: "received")) == .event(.sessionEnded(
                SessionID(sessionID),
                stamp: fixtureStamp,
            )))
        }

        @Test func `completed is ignored`() {
            #expect(decodeFrame(hookFrame("SessionEnd", phase: "completed")) == .ignored)
        }
    }

    /// PermissionRequest, AskUserQuestion and ExitPlanMode: the hooks Feed holds for a decision.
    struct DecisionHooks {
        @Test(arguments: DecisionHook.allCases)
        func `received asks for the Feed item`(hook: DecisionHook) {
            let expected = CmuxSignal.decisionPending(fixtureContext, requestID: hook.requestID, tool: hook.tool, stamp: fixtureStamp)
            #expect(decodeFrame(hook.frame("agent.hook.\(hook.rawValue)", phase: "received")) == expected)
        }

        @Test(arguments: DecisionHook.allCases)
        func `completed on the Feed with a decision resolves the request`(hook: DecisionHook) {
            let frame = hook.frame("feed.item.completed", phase: "completed", result: resolvedResult(hook))
            #expect(decodeFrame(frame) == .event(.decisionResolved(requestID: hook.requestID, stamp: fixtureStamp)))
        }

        @Test(arguments: DecisionHook.allCases)
        func `completed on the Feed after the timeout leaves the decision open`(hook: DecisionHook) {
            let frame = hook.frame("feed.item.completed", phase: "completed", result: timedOutResult())
            #expect(decodeFrame(frame) == .ignored)
        }

        @Test func `completed on the Feed with only an acknowledgement is ignored`() {
            #expect(decodeFrame(DecisionHook.permission.frame("feed.item.completed", phase: "completed", result: acknowledged())) ==
                .ignored)
        }

        @Test func `completed on the Feed without a result is ignored`() {
            #expect(decodeFrame(DecisionHook.permission.frame("feed.item.completed", phase: "completed")) == .ignored)
        }

        @Test(arguments: DecisionHook.allCases)
        func `completed on the agent hook is ignored`(hook: DecisionHook) {
            let frame = hook.frame("agent.hook.\(hook.rawValue)", phase: "completed", result: resolvedResult(hook))
            #expect(decodeFrame(frame) == .ignored)
        }

        @Test(arguments: DecisionHook.allCases)
        func `received on the Feed duplicates the hook and is ignored`(hook: DecisionHook) {
            #expect(decodeFrame(hook.frame("feed.item.received", phase: "received")) == .ignored)
        }

        @Test func `received without a tool name has an empty tool`() {
            let frame = hookFrame("PermissionRequest", phase: "received", requestID: permissionRequestID)
            #expect(decodeFrame(frame) == .decisionPending(fixtureContext, requestID: permissionRequestID, tool: "", stamp: fixtureStamp))
        }

        @Test func `received without a request id is ignored`() {
            var payload = hookPayload("PermissionRequest", phase: "received", tool: "Bash")
            payload["_opencode_request_id"] = nil as String?
            #expect(decodeFrame(eventFrame("agent.hook.PermissionRequest", payload: payload)) == .ignored)
        }

        @Test func `completed on the Feed without a request id is ignored`() {
            var payload = hookPayload("PermissionRequest", phase: "completed", tool: "Bash", result: resolvedResult(.permission))
            payload["_opencode_request_id"] = nil as String?
            #expect(decodeFrame(eventFrame("feed.item.completed", payload: payload)) == .ignored)
        }
    }

    struct FeedItemResolved {
        @Test(arguments: DecisionHook.allCases)
        func `resolves the replied request`(hook: DecisionHook) {
            #expect(decodeFrame(hook.replyFrame()) == .event(.decisionResolved(requestID: hook.requestID, stamp: fixtureStamp)))
        }

        /// A socket reply produces both, in either order; the reducer closes the request once.
        @Test(arguments: DecisionHook.allCases)
        func `names the same request as the Feed completion`(hook: DecisionHook) {
            let completed = hook.frame("feed.item.completed", phase: "completed", result: resolvedResult(hook))
            #expect(decodeFrame(hook.replyFrame()) == decodeFrame(completed))
        }

        @Test func `without a request id is ignored`() {
            #expect(decodeFrame(replyFrame("feed.permission.reply", params: ["mode": "once"])) == .ignored)
        }

        @Test func `a request id outside the params is ignored`() {
            let frame = eventFrame("feed.item.resolved", payload: ["request_id": permissionRequestID, "mode": "once"])
            #expect(decodeFrame(frame) == .ignored)
        }
    }

    struct FeedTelemetry {
        @Test func `a received item duplicates its hook and is ignored`() {
            #expect(decodeFrame(eventFrame("feed.item.received", payload: hookPayload("UserPromptSubmit", phase: "received"))) == .ignored)
        }

        @Test func `a completed item for another hook is ignored`() {
            #expect(decodeFrame(eventFrame("feed.item.completed", payload: hookPayload("Stop", phase: "completed"))) == .ignored)
        }
    }

    struct UnusedHooks {
        @Test func `session start is ignored`() {
            #expect(decodeFrame(hookFrame("SessionStart", phase: "received")) == .ignored)
        }

        @Test func `subagent stop is ignored`() {
            #expect(decodeFrame(hookFrame("SubagentStop", phase: "completed")) == .ignored)
        }

        @Test func `a notification is ignored`() {
            #expect(decodeFrame(eventFrame("notification.created", payload: ["notification_id": "n-1"])) == .ignored)
        }
    }
}
