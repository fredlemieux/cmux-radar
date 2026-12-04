internal import os
internal import RadarCmux
internal import RadarCore

// The safety check before Radar types into a tab (docs/SPEC.md §4, `reply`). Counts and reasons
// only are logged, never content.

private let typingLog = Logger(subsystem: "cmux-radar", category: "typing")

extension RadarStore {
    /// A reply (typed text or a numbered chip) lands in the tab, so the agent that owns it must
    /// still be running: once it exits, the tab is a shell and the text would run as a command.
    /// Checked before the other checks, so nothing can change the session between them and the
    /// send. A session that fails is marked, and its card offers Jump only. Feed answers don't type.
    /// Returns the notice to show when typing is refused, nil when it may go ahead.
    func typingRefusal(_ intent: CardIntent, on cardID: String, shown: String?) async -> String? {
        let id = SessionID(cardID)
        guard let session = state.sessions[id], case .reply? = sessionAction(for: intent, on: session, shown: shown) else {
            return nil
        }
        guard await files.isAgentRunning(id) else {
            typingLog.notice("reply refused: the agent process isn't running")
            apply(.agentExited(id))
            return "That agent has exited, so Radar won't type into its tab. Jump to see it."
        }
        return nil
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
