public import RadarCore

// The decisions the app's store makes around the socket: what a user action sends, what a Feed
// lookup means to the reducer, and when to re-read Feed. Pure; the store only does the I/O.

/// Whether Radar is talking to cmux, for the menu bar popover.
public enum CmuxConnection: Equatable, Sendable {
    case connecting
    case connected
    /// cmux refused Radar; the user has to change cmux's socket control mode.
    case refused(String)
    /// cmux isn't reachable (not running, or no socket yet).
    case unavailable(String)

    /// The state a stream problem leaves the connection in. A dropped connection is being retried.
    public init(_ problem: CmuxProblem) {
        switch problem {
        case let .refused(message):
            self = .refused(message)
        case let .unavailable(message):
            self = .unavailable(message)
        case .dropped:
            self = .connecting
        }
    }
}

/// The socket calls that carry out `action` on `session`, in order; empty when there's nothing
/// sound to send (no surface to type into, or an answer that doesn't fit the open question).
/// Callers check `isAllowed` first. Methods and params verified against cmux 0.64.22
/// (docs/SPEC.md §4).
public func cmuxRequests(for action: SessionAction, on session: Session) -> [CmuxRequest] {
    var requests: [CmuxRequest] = []
    switch action {
    case let .reply(text):
        requests = typing(text, into: session)
    case let .allow(scope, requestID):
        requests = [permissionReply(requestID, mode: scope == .always ? "always" : "once")]
    case let .deny(_, requestID):
        requests = [permissionReply(requestID, mode: "deny")]
    case let .answer(choices, requestID):
        requests = selections(choices, in: session.pending).map { [questionReply(requestID, selections: $0)] } ?? []
    case let .approvePlan(requestID):
        requests = [planReply(requestID, mode: "manual", feedback: nil)]
    case let .rejectPlan(feedback, requestID):
        requests = [planReply(requestID, mode: "deny", feedback: feedback)]
    case .jump:
        requests = jump(to: session)
    }
    return requests
}

/// `surface.send_text` pastes without submitting, so `surface.send_key enter` follows.
func typing(_ text: String, into session: Session) -> [CmuxRequest] {
    guard let surfaceID = session.surfaceID else {
        return []
    }
    var target: [String: CmuxValue] = ["surface_id": .string(surfaceID)]
    if let workspaceID = session.workspaceID {
        target["workspace_id"] = .string(workspaceID)
    }
    return [
        CmuxRequest(method: "surface.send_text", params: target.merging(["text": .string(text)]) { _, new in new }),
        CmuxRequest(method: "surface.send_key", params: target.merging(["key": .string("enter")]) { _, new in new }),
    ]
}

/// cmux's `feed.jump` only reports whether it knows the workstream (it doesn't focus anything
/// over the socket in 0.64.22), so a known surface is also focused with `surface.focus`.
func jump(to session: Session) -> [CmuxRequest] {
    var requests = [CmuxRequest(method: "feed.jump", params: ["workstream_id": .string(session.id.rawValue)])]
    if let surfaceID = session.surfaceID {
        var params: [String: CmuxValue] = ["surface_id": .string(surfaceID)]
        if let workspaceID = session.workspaceID {
            params["workspace_id"] = .string(workspaceID)
        }
        requests.append(CmuxRequest(method: "surface.focus", params: params))
    }
    return requests
}

func permissionReply(_ requestID: String, mode: String) -> CmuxRequest {
    CmuxRequest(method: "feed.permission.reply", params: ["request_id": .string(requestID), "mode": .string(mode)])
}

func questionReply(_ requestID: String, selections: [String]) -> CmuxRequest {
    CmuxRequest(method: "feed.question.reply", params: ["request_id": .string(requestID), "selections": .strings(selections)])
}

/// Approving sends `manual` (edits still ask), the conservative choice cmux's own Feed TUI makes
/// when the plan names no default mode. Rejecting is mode `deny`.
func planReply(_ requestID: String, mode: String, feedback: String?) -> CmuxRequest {
    var params: [String: CmuxValue] = ["request_id": .string(requestID), "mode": .string(mode)]
    if let feedback {
        params["feedback"] = .string(feedback)
    }
    return CmuxRequest(method: "feed.exit_plan.reply", params: params)
}

/// One answer per question, by position: cmux pairs `selections[i]` with question `i`. An answer
/// is the chosen options' labels in the question's order, joined with ", " for a multi-select
/// question, as cmux's own Feed panel does. Option ids repeat across questions, so each choice is
/// looked up in its own question only. Questions past the last choice get no answer.
///
/// Nil when there is nothing sound to send: the open decision isn't a question, or a choice is
/// empty or names an option its question doesn't list. cmux would hand the agent a blank answer.
func selections(_ choices: [[String]], in decision: PendingDecision?) -> [String]? {
    guard case let .question(_, questions)? = decision else {
        return nil
    }
    var answers: [String] = []
    for (question, chosen) in zip(questions, choices) {
        guard let text = answer(chosen, to: question) else {
            return nil
        }
        answers.append(text)
    }
    return answers
}

/// The labels of `chosen`, or nil when it is empty or names an option `question` doesn't list.
func answer(_ chosen: [String], to question: Question) -> String? {
    var labels: [String] = []
    for option in question.options where chosen.contains(option.id) {
        labels.append(option.label)
    }
    return labels.count == Set(chosen).count && !labels.isEmpty ? labels.joined(separator: ", ") : nil
}

/// The decision a pending signal names, built from Feed's copy of it (the stream redacts the
/// text). Nil when Feed no longer holds it: it was answered or timed out before the lookup,
/// which is also how replayed, long-resolved requests are dropped.
public func decisionEvent(
    _ context: SessionContext,
    requestID: String,
    stamp: Stamp,
    listed: [FeedDecision],
) -> RadarEvent? {
    for item in listed where item.decision.requestID == requestID {
        return .decisionRequested(context, item.decision, stamp: stamp)
    }
    return nil
}

/// A `feed.list` read as reducer events: each held decision opens on its session, then any other
/// open decision is closed. `stamp` is the stream position the list was read at. A decision
/// opens at the time Feed created it, so its countdown shows the time Feed really has left.
public func bootstrapEvents(_ listed: [FeedDecision], stamp: Stamp) -> [RadarEvent] {
    var events: [RadarEvent] = []
    for item in listed {
        let opened = Stamp(seq: stamp.seq, time: item.createdAt ?? stamp.time)
        events.append(.decisionRequested(SessionContext(id: item.sessionID, cwd: item.cwd), item.decision, stamp: opened))
    }
    events.append(decisionsListed(listed, stamp: stamp))
    return events
}

/// Whether a pending request needs its own `feed.list` lookup. One from at or before the
/// position Feed was last read at (a launch replay) is already covered by that read: Feed either
/// held it, and it is open, or had let it go.
public func needsLookup(_ stamp: Stamp, bootstrappedAt: UInt64?) -> Bool {
    guard let bootstrappedAt else {
        return true
    }
    return stamp.seq > bootstrappedAt
}

/// The position a bootstrap read sits at: the last event before `nextSeq`.
public func bootstrapSeq(nextSeq: UInt64) -> UInt64 {
    nextSeq > 0 ? nextSeq - 1 : 0
}

/// cmux restarted: the ack carries a different boot id than the last one seen, or (without boot
/// ids) the stream's next position is at or behind events Radar already applied. cmux numbers its
/// stream per process, so every new event would look stale: start over.
public func cmuxRestarted(_ state: RadarState, nextSeq: UInt64, bootID: String?, lastBootID: String?) -> Bool {
    if bootID != nil, lastBootID != nil {
        return isNewBoot(bootID, after: lastBootID)
    }
    for session in state.sessions.values where session.lastSeq >= nextSeq {
        return true
    }
    return false
}

/// Feed is read on the first ack (anything already pending), after a gap and after a cmux
/// restart (decisions may have opened or closed unseen). A clean resume replays what was missed,
/// so it needs no read.
public func needsBootstrap(gap: Bool, restarted: Bool, hasBootstrapped: Bool) -> Bool {
    gap || restarted || !hasBootstrapped
}
