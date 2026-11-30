// MUTATION-VERIFIED: n/a — shared fixtures
import Foundation
import RadarCore
import Testing

// Frames built to the shapes cmux 0.64.22's source writes; ids, paths and times are made up.
//
// - Envelope: `CmuxEventBus.publish` (Sources/CmuxEventBus.swift).
// - Ack and heartbeat: `CmuxEventBus.subscribe` / `heartbeat`.
// - Agent hook payload: `CmuxEventBus.workstreamPayload` and `publishWorkstreamEvent`
//   (Sources/CmuxEventPublishing.swift). Every hook is published twice per phase, as
//   `agent.hook.<HookEventName>` and `feed.item.<phase>`, with the same payload.
// - Request ids: the Claude hook fallback `<source>-<session>-<raw event>-<tool>-<ms>`
//   (CLI/cmux.swift, the Feed hook handler).

let bootID = "0F221057-0000-0000-0000-00000000B007"
let claudeSessionUUID = "11111111-2222-3333-4444-555555555555"
let sessionID = "claude-\(claudeSessionUUID)"
let workspaceID = "AAAAAAAA-0000-0000-0000-000000000001"
let surfaceID = "BBBBBBBB-0000-0000-0000-000000000002"
let frameSurfaceID = "CCCCCCCC-0000-0000-0000-000000000003"
let frameWorkspaceID = "EEEEEEEE-0000-0000-0000-000000000005"
let cwd = "/Users/dev/code/api"
let permissionRequestID = requestID(raw: "PermissionRequest", tool: "Bash")

/// 2026-11-24T10:00:00.250Z, the time every fixture frame occurred at.
let occurred = Date(timeIntervalSince1970: 1_795_514_400.25)

/// The request id the cmux CLI gives a Claude hook that brings none of its own. `raw` is Claude's
/// own hook name, before cmux renames AskUserQuestion and ExitPlanMode permission requests.
func requestID(raw: String, tool: String, millis: Int = 1_795_514_400_000) -> String {
    "claude-\(claudeSessionUUID)-\(raw)-\(tool)-\(millis)"
}

/// A JSON value written as a Swift literal; `nil` becomes JSON `null`. A literal
/// `JSONSerialization` can't encode fails the test, so a broken fixture can't pass as "ignored".
func json(_ object: [String: Any?]) -> String {
    jsonText(cleaned(object))
}

/// The JSON text of an already-cleaned value; records a test failure when it can't be encoded.
func jsonText(_ value: Any) -> String {
    guard JSONSerialization.isValidJSONObject(value),
          let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
          let text = String(bytes: data, encoding: .utf8)
    else {
        Issue.record("fixture is not encodable as JSON: \(value)")
        return ""
    }
    return text
}

/// Swaps `nil` for `NSNull`, at every depth, so `JSONSerialization` accepts the literal.
func cleaned(_ object: [String: Any?]) -> [String: Any] {
    object.mapValues(cleanedValue)
}

private func cleanedValue(_ value: Any?) -> Any {
    if let nested = value as? [String: Any?] {
        return cleaned(nested)
    }
    if let list = value as? [Any?] {
        return list.map(cleanedValue)
    }
    return value ?? NSNull()
}

/// `Feed`'s acknowledgement of a telemetry hook, the `result` of its `completed` phase.
func acknowledged() -> [String: Any?] {
    ["status": "acknowledged"]
}

/// An agent hook payload. Claude's text fields are redacted to their lengths.
func hookPayload(
    _ hook: String,
    phase: String,
    surface: String? = surfaceID,
    tool: String? = nil,
    requestID: String? = nil,
    result: [String: Any?]? = nil,
) -> [String: Any?] {
    var payload: [String: Any?] = [
        "session_id": sessionID,
        "hook_event_name": hook,
        "_source": "claude",
        "workspace_id": workspaceID,
        "surface_id": surface,
        "cwd": cwd,
        "tool_name": tool,
        "is_error": nil,
        "_opencode_request_id": requestID ?? "claude-\(claudeSessionUUID)-\(hook)-\(tool ?? "")-1795514400000",
        "_ppid": 4242,
        "_received_at": "2026-11-24T10:00:00.240Z",
        "tool_input": nil,
        "tool_input_length": 27,
        "context": nil,
        "context_length": 512,
        "redacted_fields": ["tool_input", "context"],
        "phase": phase,
    ]
    if let result {
        payload["result"] = result
    }
    return payload
}

/// An event frame. A workstream event puts the same workspace and surface on the frame and the
/// payload; tests that need them to differ pass `workspace` and `surface` explicitly.
func eventFrame(
    _ name: String,
    seq: UInt64 = 42,
    occurredAt: String = "2026-11-24T10:00:00.250Z",
    source: String = "claude",
    workspace: String? = workspaceID,
    surface: String? = surfaceID,
    payload: [String: Any?],
) -> String {
    json([
        "type": "event",
        "protocol": "cmux-events",
        "version": 1,
        "boot_id": bootID,
        "seq": seq,
        "id": "\(bootID)-\(seq)",
        "name": name,
        "category": name.split(separator: ".").first.map(String.init),
        "source": source,
        "occurred_at": occurredAt,
        "workspace_id": workspace,
        "surface_id": surface,
        "pane_id": nil,
        "window_id": nil,
        "payload": payload,
    ])
}

/// The `agent.hook.<hook>` frame of a hook phase. Telemetry hooks complete with an acknowledgement.
func hookFrame(_ hook: String, phase: String, surface: String? = surfaceID, tool: String? = nil, requestID: String? = nil) -> String {
    let result = phase == "completed" ? acknowledged() : nil
    let payload = hookPayload(hook, phase: phase, surface: surface, tool: tool, requestID: requestID, result: result)
    return eventFrame("agent.hook.\(hook)", surface: surface, payload: payload)
}

/// The subscription ack (`CmuxEventBus.subscribe`).
func ackFrame(gap: Bool, nextSeq: UInt64?, boot: String = bootID) -> String {
    var resume: [String: Any?] = [
        "after_seq": 10,
        "requested_after_seq": 10,
        "oldest_seq": 5,
        "latest_seq": 99,
        "next_seq": nextSeq,
        "gap": gap,
    ]
    if gap {
        resume["gap_reason"] = "requested sequence is older than the retained in-memory event log"
    }
    return json([
        "type": "ack",
        "protocol": "cmux-events",
        "version": 1,
        "boot_id": boot,
        "subscription_id": "DDDDDDDD-0000-0000-0000-0000000000A1",
        "heartbeat_interval_seconds": 15,
        "replay_count": 0,
        "resume": resume,
        "filters": ["names": [String](), "categories": ["agent", "feed"]] as [String: Any?],
    ])
}

/// A heartbeat (`CmuxEventBus.heartbeat`).
let heartbeatFrame = json([
    "type": "heartbeat",
    "protocol": "cmux-events",
    "version": 1,
    "boot_id": bootID,
    "subscription_id": "DDDDDDDD-0000-0000-0000-0000000000A1",
    "latest_seq": 99,
    "occurred_at": "2026-11-24T10:00:15.000Z",
])

let fixtureStamp = Stamp(seq: 42, time: occurred)

let fixtureContext = SessionContext(id: SessionID(sessionID), cwd: cwd, workspaceID: workspaceID, surfaceID: surfaceID)

/// The hooks cmux holds open for a Feed decision (`FeedCoordinator.isBlockingDecisionEvent`), by
/// their wire name. cmux's CLI renames Claude's PermissionRequest for the AskUserQuestion and
/// ExitPlanMode tools to the tool's name (`FeedEventClassifier.dedicatedApprovalEvent`); the
/// request id keeps Claude's own hook name.
enum DecisionHook: String, CaseIterable, Sendable {
    case permission = "PermissionRequest"
    case question = "AskUserQuestion"
    case plan = "ExitPlanMode"

    var tool: String {
        switch self {
        case .permission: "Bash"
        case .question: "AskUserQuestion"
        case .plan: "ExitPlanMode"
        }
    }

    var requestID: String {
        RadarCmuxTests.requestID(raw: "PermissionRequest", tool: tool)
    }

    /// What the user chose, as `FeedSocketEncoding.decisionDict` writes it.
    func decision() -> [String: Any?] {
        switch self {
        case .permission: ["kind": "permission", "mode": "once"]
        case .question: ["kind": "question", "selections": ["Feature flag"]]
        case .plan: ["kind": "exit_plan", "mode": "manual"]
        }
    }

    /// A phase of this hook as the frame `name` publishes it (`agent.hook.<hook>` or `feed.item.<phase>`).
    func frame(_ name: String, phase: String, result: [String: Any?]? = nil) -> String {
        eventFrame(name, payload: hookPayload(rawValue, phase: phase, tool: tool, requestID: requestID, result: result))
    }
}

let feedItemID = "DDDDDDDD-0000-0000-0000-000000000004"

/// `completed`'s result once the user decided (`FeedSocketEncoding.payload(for: .resolved)`).
func resolvedResult(_ hook: DecisionHook) -> [String: Any?] {
    ["status": "resolved", "item_id": feedItemID, "decision": hook.decision()]
}

/// `completed`'s result when Feed stopped waiting after 120 s (`.timedOut`).
func timedOutResult() -> [String: Any?] {
    ["status": "timed_out", "item_id": feedItemID]
}

/// The `feed.item.resolved` frame cmux publishes after a successful v2 socket reply
/// (`CmuxSocketEventMapper.publishResult`): the method, its params as sent, and its result.
func replyFrame(_ method: String, params: [String: Any?], seq: UInt64 = 42) -> String {
    eventFrame(
        "feed.item.resolved",
        seq: seq,
        source: "socket.v2",
        workspace: nil,
        surface: nil,
        payload: ["method": method, "params": params, "result": ["delivered": true] as [String: Any?]],
    )
}

extension DecisionHook {
    /// This decision's reply as Radar or the cmux CLI sends it.
    func replyFrame(seq: UInt64 = 42) -> String {
        switch self {
        case .permission:
            RadarCmuxTests.replyFrame("feed.permission.reply", params: ["request_id": requestID, "mode": "once"], seq: seq)
        case .question:
            RadarCmuxTests.replyFrame("feed.question.reply", params: ["request_id": requestID, "selections": ["Feature flag"]], seq: seq)
        case .plan:
            RadarCmuxTests.replyFrame("feed.exit_plan.reply", params: ["request_id": requestID, "mode": "manual"], seq: seq)
        }
    }
}
