internal import RadarCmux
internal import RadarCore

// The notice line's text for answers Radar didn't send, or sent only in part. No em dashes: this
// is user-facing copy.

/// Why a reply wasn't typed, by what the agent check found.
nonisolated func typingNotice(for check: AgentCheck) -> String {
    switch check {
    case .exited, .pidReused:
        "That agent has exited, so Radar won't type into its tab. Jump to see it."
    case .suspended:
        "That agent is suspended, so Radar won't type into its tab. Jump to see it."
    case .notInForeground:
        "Another program has that tab's terminal, so Radar won't type into it. Jump to see it."
    case .otherTab:
        "That session now runs in another tab, so Radar won't type into this one. Jump to find it."
    case .unconfirmed, .running:
        "Radar can't confirm this agent is running in its tab, so it won't type into it. Jump to answer there."
    }
}

/// The session moved to another tab while Radar checked the one it was in.
nonisolated let movedDuringCheckNotice = "That session moved to another tab while Radar checked it, so nothing was typed. Try again."

/// What to say when only part of an answer went out; nil when all of it or none of it did.
nonisolated func outcomeNotice(_ outcome: SendOutcome) -> String? {
    switch outcome {
    case .partlySent:
        "The text reached the tab but Enter didn't. Press Enter there instead of sending it again."
    case .enterWithheld:
        "The text reached the tab, but the agent left before Enter, so Radar didn't press it. Check the tab before pressing Enter."
    case .sent, .nothingSent:
        nil
    }
}

/// What to tell the user when cmux didn't accept a call. A closed tab gets a plain explanation
/// instead of cmux's raw error.
nonisolated func sendFailureNotice(_ method: String, _ reply: CmuxReply) -> String {
    if isClosedTab(reply) {
        return "That tab is closed. Jump or open cmux to find the session."
    }
    return "cmux didn't accept \(method): \(String(describing: reply))"
}

/// Why an action wasn't sent, for the notice line.
nonisolated func refusalNotice(for action: SessionAction) -> String {
    if case .reply = action {
        return "Radar only types into a session that is waiting and has a terminal tab to type into."
    }
    return "This decision is no longer open, or Feed has stopped waiting for it. Jump to the tab to answer it there."
}
