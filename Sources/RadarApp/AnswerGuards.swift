internal import Foundation
internal import RadarCore

// Pure checks the store makes before sending an answer, beyond `isAllowed`: a decision must have
// been on screen long enough to have been read, and one answer per session goes out at a time.

/// How long a decision stays inert after it first appears. A decision that replaces another
/// re-renders the card under the pointer; a click aimed at the old one must not land on it.
nonisolated let armingDelay: TimeInterval = 0.75

/// How long a session stays locked after an answer if cmux reports nothing back.
nonisolated let sendLockTimeout: TimeInterval = 5

/// When each open decision first appeared: new ones are noted at `now`, closed ones forgotten.
nonisolated func noteShown(_ state: RadarState, in shownAt: [String: Date], now: Date) -> [String: Date] {
    var noted: [String: Date] = [:]
    for requestID in state.sessions.values.compactMap(\.pending?.requestID) {
        noted[requestID] = shownAt[requestID] ?? now
    }
    return noted
}

/// Whether the decision a card shows has been up long enough to act on. No decision: armed.
nonisolated func isArmed(_ requestID: String?, shownAt: [String: Date], now: Date) -> Bool {
    guard let requestID else {
        return true
    }
    guard let since = shownAt[requestID] else {
        return false
    }
    return now.timeIntervalSince(since) >= armingDelay
}

/// An answer sent to a session, and what the session looked like then.
nonisolated struct SendLock: Equatable {
    let since: Date
    let lastSeq: UInt64
    let requestID: String?
}

/// A session stays locked after an answer until cmux reports on it (a newer event, or the
/// decision closing), or the timeout passes. cmux's echo takes a hook round trip, so without this
/// a double click passes every other check and types or answers twice.
nonisolated func isLocked(_ lock: SendLock?, on session: Session, now: Date) -> Bool {
    guard let lock else {
        return false
    }
    let heardBack = session.lastSeq > lock.lastSeq || session.pending?.requestID != lock.requestID
    return !heardBack && now.timeIntervalSince(lock.since) < sendLockTimeout
}
