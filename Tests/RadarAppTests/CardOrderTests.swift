// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCore
import RadarUI
import Testing

private let home = "/home/tester"
private let start = Date(timeIntervalSince1970: 1_795_514_400)
private let id = SessionID("claude-11111111-2222-3333-4444-555555555555")
private let permission = PendingDecision.permission(requestID: "r1", tool: "Bash", input: "make test")
private func session(_ state: SessionState = .waiting, pending: PendingDecision? = nil, surface: String? = "S1") -> Session {
    var session = Session(
        context: SessionContext(id: id, cwd: "\(home)/code/api", workspaceID: "W1", surfaceID: surface),
        state: state,
        at: Stamp(seq: 1, time: start),
    )
    session.pending = pending
    session.pendingSince = pending.map { _ in start }
    return session
}

private func card(_ session: Session, at seconds: TimeInterval = 0) -> SessionCardModel? {
    cardModel(session, now: start.addingTimeInterval(seconds), home: home, policy: .standard)
}

enum CardOrderTests {
    struct Order {
        private func waiting(_ raw: String, since: TimeInterval?) -> Session {
            var waiting = Session(
                context: SessionContext(id: SessionID(raw), cwd: "/work", surfaceID: "S1"),
                state: .needsPermission,
                at: Stamp(seq: 1, time: start),
            )
            waiting.pending = .permission(requestID: "r-\(raw)", tool: "Bash", input: "ls")
            waiting.pendingSince = since.map { start.addingTimeInterval($0) }
            return waiting
        }

        private func order(_ sessions: [Session]) -> [String] {
            var state = RadarState()
            for session in sessions {
                state.sessions[session.id] = session
            }
            return cardModels(state, now: start, home: home).map(\.id)
        }

        @Test func `puts the oldest decision first within a status`() {
            #expect(order([waiting("claude-b", since: 5), waiting("claude-a", since: 9)]) == ["claude-b", "claude-a"])
        }

        @Test func `breaks a tie by session id`() {
            #expect(order([waiting("claude-b", since: 5), waiting("claude-a", since: 5)]) == ["claude-a", "claude-b"])
        }

        @Test func `lists ids in the order cards are built in, without building them`() {
            var idle = waiting("claude-c", since: nil)
            idle.pending = nil
            idle.state = .idle
            var ended = waiting("claude-d", since: nil)
            ended.state = .ended
            let sessions = [idle, waiting("claude-b", since: 5), ended, waiting("claude-a", since: 9)]
            var state = RadarState()
            for session in sessions {
                state.sessions[session.id] = session
            }
            #expect(cardOrder(state) == order(sessions))
        }

        @Test func `puts decisions before plain waiting`() {
            var plain = waiting("claude-a", since: nil)
            plain.pending = nil
            plain.state = .waiting
            #expect(order([plain, waiting("claude-z", since: 5)]) == ["claude-z", "claude-a"])
        }
    }

    struct CardIDs {
        @Test func `is the session id, with or without a decision`() {
            #expect(card(session(.needsPermission, pending: permission))?.id == id.rawValue)
        }

        @Test func `is armed once its decision has been shown long enough`() {
            let shown = session(.needsPermission, pending: permission)
            let model = cardModel(shown, now: start.addingTimeInterval(1), home: home, policy: .standard, shownAt: ["r1": start])
            #expect(model?.armed == true)
        }

        @Test func `isn't armed while it has just moved`() {
            let shown = session(.needsPermission, pending: permission)
            let model = cardModel(
                shown,
                now: start.addingTimeInterval(1),
                home: home,
                policy: .standard,
                shownAt: ["r1": start],
                movedAt: [id.rawValue: start.addingTimeInterval(0.9)],
            )
            #expect(model?.armed == false)
        }

        @Test func `isn't armed while its decision is new`() {
            let shown = session(.needsPermission, pending: permission)
            let model = cardModel(shown, now: start.addingTimeInterval(0.2), home: home, policy: .standard, shownAt: ["r1": start])
            #expect(model?.armed == false)
        }
    }
}
