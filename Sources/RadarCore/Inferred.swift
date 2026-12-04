// What Radar infers without an event from the agent (docs/SPEC.md §3, "Closed tabs" and "Typing
// blocked"): a tab gone from a tree read, or a tab Radar can't safely type into.

/// What Radar infers without an event from the agent: a tab gone from the tree, or a tab Radar
/// can't safely type into.
func applyInferred(_ state: RadarState, _ event: RadarEvent) -> RadarState {
    var next = state
    switch event {
    case let .surfacesListed(surfaceIDs, seq):
        next.sessions = next.sessions.mapValues { lostItsTab($0, listed: surfaceIDs, asOf: seq) ? tabMissing($0, asOf: seq) : $0 }
    case let .typingRefused(id, seq):
        next.sessions[id] = next.sessions[id].map { blockTyping($0, asOf: seq) }
    default:
        break
    }
    return next
}

/// Ended because a tree read at `seq` no longer listed its tab. It keeps its last activity time,
/// because Radar can't tell when the tab closed, and takes the read's stream position, so only an
/// event from after the read brings it back (`takesTurnEvent`).
private func tabMissing(_ session: Session, asOf seq: UInt64) -> Session {
    var updated = closed(session)
    updated.endedByMissingTab = true
    updated.lastSeq = max(seq, session.lastSeq)
    return updated
}

/// Jump only, unless an event newer than the check (`seq`) already showed the agent in its tab.
private func blockTyping(_ session: Session, asOf seq: UInt64) -> Session {
    guard session.lastSeq <= seq else {
        return session
    }
    var updated = session
    updated.typingBlocked = true
    return updated
}

/// The session's surface is missing from a tree read at `seq`. A session without a surface is
/// never judged, and one with events after the read began may live in a tab the read missed.
func lostItsTab(_ session: Session, listed surfaceIDs: Set<String>, asOf seq: UInt64) -> Bool {
    guard let surfaceID = session.surfaceID, session.lastSeq <= seq, session.state != .ended else {
        return false
    }
    let listed = surfaceIDs.contains(surfaceID.uppercased())
    return !listed
}
