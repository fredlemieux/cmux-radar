public import RadarCore

/// What one cmux event frame means to Radar.
public enum CmuxSignal: Equatable, Sendable {
    /// A change the reducer applies as is.
    case event(RadarEvent)
    /// An agent is blocked on a permission, question or plan. The stream redacts the text, so the
    /// caller fetches the Feed item by `requestID` (`feed.list`) and builds the decision from it.
    case decisionPending(SessionContext, requestID: String, tool: String, stamp: Stamp)
    /// The subscription ack. `gap` means events were lost: re-bootstrap before continuing.
    ///
    /// `bootID` names the cmux process. cmux restarts `seq` at 1 under a new boot id, and its
    /// `gap` only compares the requested seq with this process's bounds, so it can miss a
    /// restart. Persist `bootID` with the seq: a different one is a restart, to be handled as a
    /// gap rebuilt from an empty state, because seqs from two boots don't compare (`Stamp`).
    case resumed(gap: Bool, nextSeq: UInt64, bootID: String?)
    /// Heartbeats, duplicates and events Radar doesn't use.
    case ignored
}

/// Decodes one NDJSON line from `cmux events`. Never throws: anything unreadable is `.ignored`.
public func decodeFrame(_ line: String) -> CmuxSignal {
    if let frame = decodeJSON(WireFrame.self, from: line) {
        return signal(for: frame)
    }
    return .ignored
}

func signal(for frame: WireFrame) -> CmuxSignal {
    if frame.type == "ack" {
        return resumed(frame.resume, bootID: frame.bootID)
    }
    if frame.type == "event", let seq = frame.seq, let time = frame.occurredAt.flatMap(cmuxDate) {
        return eventSignal(frame, stamp: Stamp(seq: seq, time: time))
    }
    return .ignored
}

func resumed(_ resume: WireResume?, bootID: String?) -> CmuxSignal {
    if let nextSeq = resume?.nextSeq {
        return .resumed(gap: resume?.gap == true, nextSeq: nextSeq, bootID: bootID)
    }
    return .ignored
}

/// `feed.item.resolved` is published only for replies sent over the v2 socket (Radar, the cmux CLI
/// and TUI), not for clicks in cmux's own Feed panel, so `feed.item.completed` is the main close.
func eventSignal(_ frame: WireFrame, stamp: Stamp) -> CmuxSignal {
    let name = frame.name ?? ""
    if name == "feed.item.resolved" {
        return resolved(frame.payload?.params?.requestID, stamp: stamp)
    }
    if name == "feed.item.completed", isDecisionHook(frame.payload?.hookEventName) {
        return decisionCompleted(frame.payload, stamp: stamp)
    }
    if name.hasPrefix("agent.hook."), let context = sessionContext(frame) {
        return hookSignal(frame.payload, context: context, stamp: stamp)
    }
    return .ignored
}

/// Feed publishes a decision hook's `completed` when the user decided (`result.status` is
/// `resolved`) or when it stopped waiting after 120 s (`timed_out`). After a timeout the agent is
/// still blocked, on its own terminal prompt, so the decision stays open and Radar's ageing shows
/// it as "answer in terminal" (docs/SPEC.md §3).
func decisionCompleted(_ payload: WirePayload?, stamp: Stamp) -> CmuxSignal {
    if payload?.result?.status == "resolved" {
        return resolved(payload?.hookRequestID, stamp: stamp)
    }
    return .ignored
}

func resolved(_ requestID: String?, stamp: Stamp) -> CmuxSignal {
    if let requestID {
        return .event(.decisionResolved(requestID: requestID, stamp: stamp))
    }
    return .ignored
}

/// The session a hook frame belongs to. The payload's surface and workspace win; the frame's are
/// the fallback (the payload's surface is sometimes null). Only the session id is required: cmux
/// sends a null cwd when the agent gave none, and an empty cwd leaves the session's own in place.
func sessionContext(_ frame: WireFrame) -> SessionContext? {
    if let payload = frame.payload, let sessionID = payload.sessionID {
        return SessionContext(
            id: SessionID(sessionID),
            cwd: payload.cwd ?? "",
            workspaceID: payload.workspaceID ?? frame.workspaceID,
            surfaceID: payload.surfaceID ?? frame.surfaceID,
        )
    }
    return nil
}

/// cmux publishes each hook twice, `received` then `completed`; Radar takes one phase per hook.
/// A decision hook's `completed` is read from its `feed.item.completed` copy instead (above).
func hookSignal(_ payload: WirePayload?, context: SessionContext, stamp: Stamp) -> CmuxSignal {
    let hook = payload?.hookEventName ?? ""
    let phase = payload?.phase ?? ""
    if phase == "received" {
        return receivedHook(hook, payload: payload, context: context, stamp: stamp)
    }
    if phase == "completed", hook == "Stop" {
        return .event(.stopped(context, stamp: stamp))
    }
    return .ignored
}

/// The hooks cmux holds open until the user decides in Feed (`FeedCoordinator.isBlockingDecisionEvent`).
/// cmux's CLI renames Claude's `PermissionRequest` for the AskUserQuestion and ExitPlanMode tools to
/// the tool's name (`FeedEventClassifier.dedicatedApprovalEvent`), so questions and plans arrive
/// under those names.
let decisionHooks: Set<String> = ["PermissionRequest", "AskUserQuestion", "ExitPlanMode"]

func isDecisionHook(_ hook: String?) -> Bool {
    decisionHooks.contains(hook ?? "")
}

func receivedHook(_ hook: String, payload: WirePayload?, context: SessionContext, stamp: Stamp) -> CmuxSignal {
    if isDecisionHook(hook) {
        return decisionRequested(payload, context: context, stamp: stamp)
    }
    switch hook {
    case "UserPromptSubmit":
        return .event(.promptSubmitted(context, stamp: stamp))
    case "PreToolUse":
        return .event(.toolStarted(context, stamp: stamp))
    case "SessionEnd":
        return .event(.sessionEnded(context.id, stamp: stamp))
    default:
        return .ignored
    }
}

func decisionRequested(_ payload: WirePayload?, context: SessionContext, stamp: Stamp) -> CmuxSignal {
    if let requestID = payload?.hookRequestID {
        return .decisionPending(context, requestID: requestID, tool: payload?.toolName ?? "", stamp: stamp)
    }
    return .ignored
}
