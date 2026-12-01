// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCore
import Testing

private let start = Date(timeIntervalSince1970: 1_795_514_400)
private let id = SessionID("claude-11111111-2222-3333-4444-555555555555")

private func session(pending requestID: String? = nil, lastSeq: UInt64 = 1) -> Session {
    var session = Session(
        context: SessionContext(id: id, cwd: "/work", surfaceID: "S1"),
        state: .waiting,
        at: Stamp(seq: lastSeq, time: start),
    )
    session.pending = requestID.map { .permission(requestID: $0, tool: "Bash", input: "ls") }
    return session
}

private func later(_ seconds: TimeInterval) -> Date {
    start.addingTimeInterval(seconds)
}

enum AnswerGuardsTests {
    struct Shown {
        @Test func `notes when a decision first appears`() {
            let state = RadarState(sessions: [id: session(pending: "r1")])
            #expect(noteShown(state, in: [:], now: start) == ["r1": start])
        }

        @Test func `keeps the first time a decision appeared`() {
            let state = RadarState(sessions: [id: session(pending: "r1")])
            #expect(noteShown(state, in: ["r1": start], now: later(5)) == ["r1": start])
        }

        @Test func `forgets a decision that has closed`() {
            let state = RadarState(sessions: [id: session()])
            #expect(noteShown(state, in: ["r1": start], now: later(5)).isEmpty)
        }
    }

    struct Arming {
        @Test func `a card without a decision is armed`() {
            #expect(isArmed(nil, shownAt: [:], now: start))
        }

        @Test func `a decision just shown is inert`() {
            #expect(!isArmed("r1", shownAt: ["r1": start], now: later(0.5)))
        }

        @Test func `a decision shown long enough is armed`() {
            #expect(isArmed("r1", shownAt: ["r1": start], now: later(0.75)))
        }

        @Test func `a decision never noted is inert`() {
            #expect(!isArmed("r1", shownAt: [:], now: later(10)))
        }
    }

    struct Locking {
        let lock = SendLock(since: start, lastSeq: 1, requestID: "r1")

        @Test func `nothing in flight is unlocked`() {
            #expect(!isLocked(nil, on: session(pending: "r1"), now: start))
        }

        @Test func `stays locked until cmux reports on the session`() {
            #expect(isLocked(lock, on: session(pending: "r1"), now: later(1)))
        }

        @Test func `unlocks when cmux reports a newer event`() {
            #expect(!isLocked(lock, on: session(pending: "r1", lastSeq: 2), now: later(1)))
        }

        @Test func `unlocks when the decision closes`() {
            #expect(!isLocked(lock, on: session(), now: later(1)))
        }

        @Test func `unlocks after the timeout`() {
            #expect(!isLocked(lock, on: session(pending: "r1"), now: later(5)))
        }
    }
}
