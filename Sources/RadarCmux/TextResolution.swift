public import RadarCore

// When the text resolver reads (docs/SPEC.md §3, "Bootstrap and resume"). Reading a transcript
// costs a file read, so it happens when a session first appears, when its turn ends, and after a
// bootstrap or resume gap, never on every event. Pure; the store does the reading.

/// The sessions to read after `event` took the state from `before` to `after`: one seen for the
/// first time, and one whose turn just ended. Never an ended session: text must not touch it.
public func sessionsNeedingText(after event: RadarEvent, from before: RadarState, to after: RadarState) -> Set<SessionID> {
    var ids: Set<SessionID> = []
    for (id, session) in after.sessions where needsText(session, after: event, from: before) {
        ids.insert(id)
    }
    return ids
}

/// Live, and new to Radar or at the end of its turn.
func needsText(_ session: Session, after event: RadarEvent, from before: RadarState) -> Bool {
    let isNew = before.sessions[session.id] == nil
    return session.state != .ended && (isNew || endsTurn(event, of: session.id))
}

/// A Stop for that session: the reply it just finished is in the transcript.
func endsTurn(_ event: RadarEvent, of id: SessionID) -> Bool {
    if case let .stopped(context, _) = event {
        return context.id == id
    }
    return false
}

/// Every session that hasn't ended: what a bootstrap or resume gap re-reads.
public func liveSessionIDs(_ state: RadarState) -> Set<SessionID> {
    var ids: Set<SessionID> = []
    for (id, session) in state.sessions where session.state != .ended {
        ids.insert(id)
    }
    return ids
}
