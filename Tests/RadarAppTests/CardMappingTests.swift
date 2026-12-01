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
private let plan = PendingDecision.plan(requestID: "p1", plan: "1. Write the tests")
private let question = PendingDecision.question(
    requestID: "q1",
    questions: [
        Question(
            prompt: "Which database?",
            options: [QuestionOption(id: "a", label: "Postgres"), QuestionOption(id: "b", label: "SQLite")],
        ),
    ],
)

private let twoQuestions = PendingDecision.question(requestID: "q2", questions: [
    Question(prompt: "Database?", options: [QuestionOption(id: "opt0", label: "Postgres")]),
    Question(prompt: "Cache?", options: [QuestionOption(id: "opt0", label: "Redis")]),
])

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

/// What a tap does on a card that shows the session's current decision.
private func act(_ intent: CardIntent, _ session: Session) -> SessionAction? {
    sessionAction(for: intent, on: session, shown: session.pending?.requestID)
}

private func card(_ session: Session, at seconds: TimeInterval = 0) -> SessionCardModel? {
    cardModel(session, now: start.addingTimeInterval(seconds), home: home, policy: .standard)
}

enum CardMappingTests {
    struct Intents {
        @Test func `a reply stays a reply`() {
            #expect(act(.reply("go"), session()) == .reply("go"))
        }

        @Test func `a chip on an open question answers it with that option`() {
            let action = act(.pick(2), session(.needsAnswer, pending: question))
            #expect(action == .answer(choices: [["b"]], requestID: "q1"))
        }

        @Test func `a chip without a question types its number`() {
            #expect(act(.pick(2), session()) == .reply("2"))
        }

        @Test func `a chip past the question's options does nothing`() {
            #expect(act(.pick(3), session(.needsAnswer, pending: question)) == nil)
        }

        @Test func `a chip on several questions does nothing`() {
            #expect(act(.pick(1), session(.needsAnswer, pending: twoQuestions)) == nil)
        }

        @Test func `allow grants the permission once`() {
            #expect(act(.allow, session(.needsPermission, pending: permission)) == .allow(.once, requestID: "r1"))
        }

        @Test func `always grants the permission always`() {
            #expect(act(.always, session(.needsPermission, pending: permission)) == .allow(.always, requestID: "r1"))
        }

        @Test func `deny refuses the permission`() {
            #expect(act(.deny, session(.needsPermission, pending: permission)) == .deny(message: nil, requestID: "r1"))
        }

        @Test func `allow approves a plan`() {
            #expect(act(.allow, session(.needsPlanApproval, pending: plan)) == .approvePlan(requestID: "p1"))
        }

        @Test func `always approves a plan too`() {
            #expect(act(.always, session(.needsPlanApproval, pending: plan)) == .approvePlan(requestID: "p1"))
        }

        @Test func `deny rejects a plan`() {
            let action = act(.deny, session(.needsPlanApproval, pending: plan))
            #expect(action == .rejectPlan(feedback: nil, requestID: "p1"))
        }

        @Test func `allow does nothing once the decision has closed`() {
            #expect(act(.allow, session()) == nil)
        }

        @Test func `deny does nothing once the decision has closed`() {
            #expect(act(.deny, session()) == nil)
        }

        @Test func `jump is always a jump`() {
            #expect(act(.jump, session()) == .jump)
        }
    }

    /// The card on screen showed one decision; by the time the tap lands another may be open.
    struct StaleCards {
        let replaced = session(.needsPermission, pending: .permission(requestID: "r2", tool: "Bash", input: "rm -rf build"))

        @Test func `allow does nothing when another decision replaced the one shown`() {
            #expect(sessionAction(for: .allow, on: replaced, shown: "r1") == nil)
        }

        @Test func `deny does nothing when another decision replaced the one shown`() {
            #expect(sessionAction(for: .deny, on: replaced, shown: "r1") == nil)
        }

        @Test func `a chip shown without a decision does nothing once a question opened`() {
            #expect(sessionAction(for: .pick(1), on: session(.needsAnswer, pending: question), shown: nil) == nil)
        }

        @Test func `a reply shown without a decision does nothing once a decision opened`() {
            #expect(sessionAction(for: .reply("go"), on: replaced, shown: nil) == nil)
        }

        @Test func `jump still jumps`() {
            #expect(sessionAction(for: .jump, on: replaced, shown: "r1") == .jump)
        }
    }

    struct CardIDs {
        @Test func `is the session id when nothing is pending`() {
            #expect(cardID(for: session()) == "claude-11111111-2222-3333-4444-555555555555")
        }

        @Test func `names the decision the card shows`() {
            #expect(cardRef(cardID(for: session(.needsPermission, pending: permission))) == CardRef(sessionID: id, requestID: "r1"))
        }

        @Test func `reads back a card without a decision`() {
            #expect(cardRef(cardID(for: session())) == CardRef(sessionID: id, requestID: nil))
        }

        @Test func `changes when another decision opens`() {
            let replaced = session(.needsPermission, pending: .permission(requestID: "r2", tool: "Bash", input: "ls"))
            #expect(cardID(for: replaced) != cardID(for: session(.needsPermission, pending: permission)))
        }

        @Test func `is the card model's id`() {
            let shown = session(.needsPermission, pending: permission)
            #expect(card(shown)?.id == cardID(for: shown))
        }
    }

    struct Statuses {
        @Test func `working stays working`() {
            #expect(cardStatus(.working) == .working)
        }

        @Test func `a question shows as waiting`() {
            #expect(cardStatus(.needsAnswer) == .waiting)
        }

        @Test func `a plan shows as a permission`() {
            #expect(cardStatus(.needsPlanApproval) == .permission)
        }

        @Test func `an ended session has no card`() {
            #expect(card(session(.ended)) == nil)
        }
    }

    struct Cards {
        @Test func `is titled after the session`() {
            #expect(card(session())?.name == "api")
        }

        @Test func `shows the cwd under the home directory as a tilde path`() {
            #expect(card(session())?.location == "~/code/api")
        }

        @Test func `shows the question prompt`() {
            #expect(card(session(.needsAnswer, pending: question))?.question == "Which database?")
        }

        @Test func `offers the question's options as numbered chips`() {
            #expect(card(session(.needsAnswer, pending: question))?.replies == [
                ReplyOption(index: 1, label: "Postgres"), ReplyOption(index: 2, label: "SQLite"),
            ])
        }

        @Test func `shows the command a permission would run`() {
            #expect(card(session(.needsPermission, pending: permission))?.permission?.command == "make test")
        }

        @Test func `shows the plan to approve`() {
            #expect(card(session(.needsPlanApproval, pending: plan))?.permission?.command == "1. Write the tests")
        }

        @Test func `counts down the time left to answer`() {
            #expect(card(session(.needsPermission, pending: permission), at: 10)?.permission?.expiresIn == "1:45 left")
        }

        @Test func `marks an expired permission`() {
            #expect(card(session(.needsPermission, pending: permission), at: 116)?.permission?.expired == true)
        }

        @Test func `can reply to a waiting session with a surface`() {
            #expect(card(session())?.canReply == true)
        }

        @Test func `can't reply without a surface`() {
            #expect(card(session(surface: nil))?.canReply == false)
        }

        @Test func `can't type into a working session`() {
            #expect(card(session(.working))?.canReply == false)
        }

        @Test func `can answer an open question`() {
            #expect(card(session(.needsAnswer, pending: question))?.canReply == true)
        }

        @Test func `offers no chips for several questions`() {
            #expect(card(session(.needsAnswer, pending: twoQuestions))?.replies == [])
        }

        @Test func `can't answer several questions from the card`() {
            #expect(card(session(.needsAnswer, pending: twoQuestions))?.canReply == false)
        }

        @Test func `can't answer an expired question`() {
            #expect(card(session(.needsAnswer, pending: question), at: 116)?.canReply == false)
        }
    }

    struct Paths {
        @Test func `keeps a path outside the home directory`() {
            #expect(displayPath("/srv/app", home: home) == "/srv/app")
        }

        @Test func `doesn't shorten a sibling that shares the home prefix`() {
            #expect(displayPath("/home/tester2/app", home: home) == "/home/tester2/app")
        }

        @Test func `shows the home directory itself as a tilde`() {
            #expect(displayPath(home, home: home) == "~")
        }

        @Test func `has no location without a cwd`() {
            #expect(displayPath("", home: home) == nil)
        }
    }

    struct Ages {
        @Test func `under a minute is now`() {
            #expect(ageText(from: start, to: start.addingTimeInterval(59)) == "now")
        }

        @Test func `counts minutes`() {
            #expect(ageText(from: start, to: start.addingTimeInterval(60)) == "1m")
        }

        @Test func `counts hours`() {
            #expect(ageText(from: start, to: start.addingTimeInterval(3600)) == "1h")
        }

        @Test func `counts days`() {
            #expect(ageText(from: start, to: start.addingTimeInterval(86400)) == "1d")
        }
    }

    struct Notices {
        @Test func `explains a refused reply`() {
            #expect(refusalNotice(for: .reply("go")).hasPrefix("Radar only types into a session that is waiting"))
        }

        @Test func `explains a refused decision`() {
            #expect(refusalNotice(for: .allow(.once, requestID: "r1")).hasPrefix("This decision is no longer open"))
        }
    }
}
