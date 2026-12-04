internal import os
internal import RadarCmux
internal import RadarCore

// Sending answers, and the safety check before Radar types into a tab (docs/SPEC.md §4, `reply`): the agent cmux
// recorded must be running now, in that tab, in the foreground of its terminal. Only the check's
// outcome is logged, never content.

private let typingLog = Logger(subsystem: "cmux-radar", category: "typing")

extension RadarStore {
    /// A reply (typed text or a numbered chip) lands in the tab. If the agent isn't in front of it,
    /// the tab may be at a shell prompt and the text would run as a command. Feed answers don't
    /// type and aren't checked. A refused session is marked Jump only (`typingRefused`); every reply
    /// checks again anyway.
    func checkTyping(_ intent: CardIntent, on cardID: String, shown: String?) async -> TypingCheck {
        let id = SessionID(cardID)
        guard let session = state.sessions[id], case .reply? = sessionAction(for: intent, on: session, shown: shown),
              let surfaceID = session.surfaceID
        else {
            return .notTyping
        }
        let check = await files.agentCheck(id, typingInto: surfaceID)
        guard check == .running else {
            typingLog.notice("reply refused: \(String(describing: check), privacy: .public)")
            apply(.typingRefused(id, seq: session.lastSeq))
            return .refused(typingNotice(for: check))
        }
        return .cleared(surfaceID: surfaceID)
    }

    /// The check again, right before Enter.
    func agentStillTypeable(_ session: Session) async -> Bool {
        guard let surfaceID = session.surfaceID else {
            return false
        }
        let check = await files.agentCheck(session.id, typingInto: surfaceID)
        if check != .running {
            typingLog.notice("enter withheld: \(String(describing: check), privacy: .public)")
        }
        return check == .running
    }

    /// Sends `requests` in order, stopping at the first cmux doesn't accept. A Feed reply's `ok`
    /// only means cmux took it: cmux 0.64.22 answers `delivered: true` even when Feed has stopped
    /// waiting, so an answer after the timeout is lost. The countdown (from Feed's `created_at`)
    /// and the reply margin are what keep answers inside the window.
    /// When typing, the agent is checked again before Enter, the keystroke that would run the text.
    @discardableResult
    func send(_ requests: [CmuxRequest], typingInto typing: Session? = nil) async -> SendOutcome {
        for (index, request) in requests.enumerated() {
            if index > 0, let typing, await !agentStillTypeable(typing) {
                return .enterWithheld
            }
            let reply: CmuxReply
            do {
                reply = try await decodeReply(client.call(request))
            } catch {
                reply = .failed(code: "socket", message: String(describing: error))
            }
            if reply != .success {
                typingLog.error("\(request.method, privacy: .public) failed: \(String(describing: reply), privacy: .public)")
                notice = sendFailureNotice(request.method, reply)
                return sendOutcome(failedAt: index)
            }
        }
        return sendOutcome(failedAt: nil)
    }
}

/// What the check before typing decided.
nonisolated enum TypingCheck: Equatable {
    /// The answer doesn't type into the tab (a Feed answer or Jump), or there is no tab to type into.
    case notTyping
    case refused(String)
    /// The agent was in front of this surface when checked.
    case cleared(surfaceID: String)

    /// Whether the check covers the session as it is now. The surface can change during the
    /// check's await (a session revived in another tab), and that tab was never checked.
    func covers(_ session: Session) -> Bool {
        guard case let .cleared(surfaceID) = self else {
            return true
        }
        return session.surfaceID == surfaceID
    }
}

/// The session a send types into, for the check before Enter; nil for anything that doesn't type.
nonisolated func typingTarget(_ action: SessionAction, _ session: Session) -> Session? {
    if case .reply = action {
        return session
    }
    return nil
}
