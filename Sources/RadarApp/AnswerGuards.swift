internal import Foundation
internal import RadarCore
internal import RadarUI

// Pure checks the store makes before sending an answer, beyond `isAllowed`: a decision must have
// been on screen long enough to have been read, and one answer per session goes out at a time.

/// How long a decision stays inert after it first appears. A decision that replaces another
/// re-renders the card under the pointer; a click aimed at the old one must not land on it.
nonisolated let armingDelay: TimeInterval = 0.75

/// How long a session stays locked after an answer if cmux reports nothing back. Longer than one
/// socket call may take (10 s receive timeout), so a slow cmux can't let a second answer start.
nonisolated let sendLockTimeout: TimeInterval = 12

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
    /// Still going out: held whatever cmux reports, until the calls return.
    let sending: Bool
}

/// A session stays locked after an answer until cmux reports on it (a newer event, or the
/// decision closing), or the timeout passes. cmux's echo takes a hook round trip, so without this
/// a double click passes every other check and types or answers twice.
nonisolated func isLocked(_ lock: SendLock?, on session: Session, now: Date) -> Bool {
    guard let lock else {
        return false
    }
    if lock.sending {
        return true
    }
    let heardBack = session.lastSeq > lock.lastSeq || session.pending?.requestID != lock.requestID
    return !heardBack && now.timeIntervalSince(lock.since) < sendLockTimeout
}

/// When each card last moved in the list: a card that appeared or changed place is noted at
/// `now`, one that kept its place keeps its time, and gone ones are forgotten. A click aimed at
/// one card must not land on another that slid under the pointer.
nonisolated func noteMoves(_ order: [String], previous: [String], movedAt: [String: Date], now: Date) -> [String: Date] {
    var noted: [String: Date] = [:]
    for (index, id) in order.enumerated() {
        let kept = previous.indices.contains(index) && previous[index] == id
        noted[id] = kept ? movedAt[id] : now
    }
    return noted
}

/// A card that grew or shrank (its summary expanded or collapsed) moved itself and every card
/// below it: their controls shifted under the pointer. Each is noted at `now`.
nonisolated func noteResize(of id: String, in order: [String], movedAt: [String: Date], now: Date) -> [String: Date] {
    var noted = movedAt
    var below = false
    for card in order {
        below = below || card == id
        if below {
            noted[card] = now
        }
    }
    return noted
}

/// The ids of the cards the list shows, in its order (`cardModels`'s), without building them.
nonisolated func cardOrder(_ state: RadarState) -> [String] {
    let listed = state.sessions.values.sorted(by: isListedBefore)
    var ids: [String] = []
    for status in [SessionStatus.permission, .waiting, .working, .idle] {
        for session in listed where cardStatus(session.state) == status {
            ids.append(session.id.rawValue)
        }
    }
    return ids
}

/// Whether a card has stayed in place long enough to act on.
nonisolated func isSettled(_ id: String, movedAt: [String: Date], now: Date) -> Bool {
    guard let moved = movedAt[id] else {
        return true
    }
    return now.timeIntervalSince(moved) >= armingDelay
}

/// How far an answer got before a call failed.
nonisolated enum SendOutcome: Equatable {
    case sent
    case nothingSent
    /// Some calls went through (typed text, but no Enter): a retry would type it again.
    case partlySent
    /// The text went through, but the agent check failed before Enter, so Radar didn't press it.
    case enterWithheld
}

/// The outcome of sending, given the index of the call that failed (nil: none did).
nonisolated func sendOutcome(failedAt index: Int?) -> SendOutcome {
    guard let index else {
        return .sent
    }
    return index == 0 ? .nothingSent : .partlySent
}
