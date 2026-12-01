// MUTATION-VERIFIED: killed 9/10 mutants on 2026-12-01 (Coordination.swift). Muter reported line 159 (`!=` to `==`) as surviving; applied by hand it fails two Restarts tests, so the report is treated as a Muter artifact
import Foundation
import RadarCmux
import RadarCore
import Testing

private let stamp = Stamp(seq: 9, time: occurred)
private let context = SessionContext(id: SessionID(sessionID), cwd: cwd, workspaceID: workspaceID, surfaceID: surfaceID)
private let question = PendingDecision.question(
    requestID: "q1",
    questions: [Question(prompt: "Which?", options: [QuestionOption(id: "a", label: "Alpha"), QuestionOption(id: "b", label: "Beta")])],
)

private func session(surface: String? = surfaceID, pending: PendingDecision? = nil) -> Session {
    var session = Session(
        context: SessionContext(id: SessionID(sessionID), cwd: cwd, workspaceID: workspaceID, surfaceID: surface),
        state: .waiting,
        at: stamp,
    )
    session.pending = pending
    return session
}

private func requests(_ action: SessionAction, on target: Session = session()) -> [CmuxRequest] {
    cmuxRequests(for: action, on: target)
}

enum CoordinationTests {
    struct Replying {
        @Test func `pastes the text into the session's surface`() {
            #expect(requests(.reply("ship it")).first == CmuxRequest(method: "surface.send_text", params: [
                "surface_id": .string(surfaceID), "workspace_id": .string(workspaceID), "text": .string("ship it"),
            ]))
        }

        @Test func `then presses enter`() {
            #expect(requests(.reply("ship it")).last == CmuxRequest(method: "surface.send_key", params: [
                "surface_id": .string(surfaceID), "workspace_id": .string(workspaceID), "key": .string("enter"),
            ]))
        }

        @Test func `sends nothing without a surface`() {
            #expect(requests(.reply("ship it"), on: session(surface: nil)).isEmpty)
        }
    }

    struct Permissions {
        @Test func `allows once`() {
            #expect(requests(.allow(.once, requestID: "r1")) == [CmuxRequest(
                method: "feed.permission.reply",
                params: ["request_id": .string("r1"), "mode": .string("once")],
            )])
        }

        @Test func `allows always`() {
            #expect(requests(.allow(.always, requestID: "r1")).first?.params["mode"] == .string("always"))
        }

        @Test func `denies without a message, which cmux doesn't take`() {
            #expect(requests(.deny(message: "no", requestID: "r1")) == [CmuxRequest(
                method: "feed.permission.reply",
                params: ["request_id": .string("r1"), "mode": .string("deny")],
            )])
        }
    }

    struct Questions {
        /// Two questions with the same option ids, as cmux makes up when the agent gives none.
        let twoQuestions = PendingDecision.question(requestID: "q2", questions: [
            Question(
                prompt: "Database?",
                options: [QuestionOption(id: "opt0", label: "Postgres"), QuestionOption(id: "opt1", label: "SQLite")],
            ),
            Question(
                prompt: "Extras?",
                options: [QuestionOption(id: "opt0", label: "Cache"), QuestionOption(id: "opt1", label: "Queue")],
                multiSelect: true,
            ),
        ])

        @Test func `answers with the option's label`() {
            #expect(requests(.answer(choices: [["b"]], requestID: "q1"), on: session(pending: question)) == [CmuxRequest(
                method: "feed.question.reply",
                params: ["request_id": .string("q1"), "selections": .strings(["Beta"])],
            )])
        }

        @Test func `answers each question with its own option's label`() {
            let sent = requests(.answer(choices: [["opt1"], ["opt0"]], requestID: "q2"), on: session(pending: twoQuestions))
            #expect(sent.first?.params["selections"] == .strings(["SQLite", "Cache"]))
        }

        @Test func `joins a multi-select answer in the question's order`() {
            let sent = requests(.answer(choices: [["opt0"], ["opt1", "opt0"]], requestID: "q2"), on: session(pending: twoQuestions))
            #expect(sent.first?.params["selections"] == .strings(["Postgres", "Cache, Queue"]))
        }

        @Test func `leaves questions past the last choice unanswered`() {
            let sent = requests(.answer(choices: [["opt1"]], requestID: "q2"), on: session(pending: twoQuestions))
            #expect(sent.first?.params["selections"] == .strings(["SQLite"]))
        }

        @Test func `sends nothing for an option id the question doesn't list`() {
            #expect(requests(.answer(choices: [["zzz"]], requestID: "q1"), on: session(pending: question)).isEmpty)
        }

        @Test func `sends nothing when one of several choices isn't listed`() {
            #expect(requests(.answer(choices: [["opt1"], ["zzz"]], requestID: "q2"), on: session(pending: twoQuestions)).isEmpty)
        }

        @Test func `sends nothing for an empty choice`() {
            #expect(requests(.answer(choices: [[]], requestID: "q1"), on: session(pending: question)).isEmpty)
        }

        @Test func `ignores choices beyond the questions`() {
            let sent = requests(.answer(choices: [["a"], ["b"]], requestID: "q1"), on: session(pending: question))
            #expect(sent.first?.params["selections"] == .strings(["Alpha"]))
        }

        @Test func `sends nothing when the open decision isn't a question`() {
            #expect(requests(.answer(choices: [["a"]], requestID: "q1")).isEmpty)
        }
    }

    struct Plans {
        @Test func `approves in manual mode`() {
            #expect(requests(.approvePlan(requestID: "p1")) == [CmuxRequest(
                method: "feed.exit_plan.reply",
                params: ["request_id": .string("p1"), "mode": .string("manual")],
            )])
        }

        @Test func `rejects with mode deny and the feedback`() {
            #expect(requests(.rejectPlan(feedback: "smaller", requestID: "p1")) == [CmuxRequest(
                method: "feed.exit_plan.reply",
                params: ["request_id": .string("p1"), "mode": .string("deny"), "feedback": .string("smaller")],
            )])
        }

        @Test func `rejects without feedback when there is none`() {
            #expect(requests(.rejectPlan(feedback: nil, requestID: "p1")).first?.params["feedback"] == nil)
        }
    }

    struct Jumping {
        @Test func `asks Feed to jump to the workstream`() {
            #expect(requests(.jump).first == CmuxRequest(method: "feed.jump", params: ["workstream_id": .string(sessionID)]))
        }

        @Test func `focuses the known surface`() {
            #expect(requests(.jump).last == CmuxRequest(
                method: "surface.focus",
                params: ["surface_id": .string(surfaceID), "workspace_id": .string(workspaceID)],
            ))
        }

        @Test func `only asks Feed without a surface`() {
            #expect(requests(.jump, on: session(surface: nil)).count == 1)
        }
    }

    struct Lookups {
        let listed = [FeedDecision(sessionID: SessionID(sessionID), cwd: cwd, decision: question)]

        @Test func `opens the decision Feed still holds`() {
            let event = decisionEvent(context, requestID: "q1", stamp: stamp, listed: listed)
            #expect(event == .decisionRequested(context, question, stamp: stamp))
        }

        @Test func `drops a request Feed no longer holds`() {
            #expect(decisionEvent(context, requestID: "gone", stamp: stamp, listed: listed) == nil)
        }
    }

    struct Bootstrapping {
        let listed = [FeedDecision(sessionID: SessionID(sessionID), cwd: cwd, decision: question)]

        @Test func `opens each held decision on its session`() {
            let opened = RadarEvent.decisionRequested(SessionContext(id: SessionID(sessionID), cwd: cwd), question, stamp: stamp)
            #expect(bootstrapEvents(listed, stamp: stamp).first == opened)
        }

        @Test func `opens a held decision at the time Feed created it`() {
            let created = occurred.addingTimeInterval(-100)
            let held = [FeedDecision(sessionID: SessionID(sessionID), cwd: cwd, decision: question, createdAt: created)]
            let opened = RadarEvent.decisionRequested(
                SessionContext(id: SessionID(sessionID), cwd: cwd),
                question,
                stamp: Stamp(seq: stamp.seq, time: created),
            )
            #expect(bootstrapEvents(held, stamp: stamp).first == opened)
        }

        @Test func `then closes every other decision`() {
            #expect(bootstrapEvents(listed, stamp: stamp).last == .decisionsListed(requestIDs: ["q1"], stamp: stamp))
        }

        @Test func `sits just before the stream's next position`() {
            #expect(bootstrapSeq(nextSeq: 12) == 11)
        }

        @Test func `sits at zero on a fresh stream`() {
            #expect(bootstrapSeq(nextSeq: 0) == 0)
        }

        @Test func `reads Feed on the first ack`() {
            #expect(needsBootstrap(gap: false, restarted: false, hasBootstrapped: false))
        }

        @Test func `reads Feed after a gap`() {
            #expect(needsBootstrap(gap: true, restarted: false, hasBootstrapped: true))
        }

        @Test func `skips Feed on a clean resume`() {
            #expect(!needsBootstrap(gap: false, restarted: false, hasBootstrapped: true))
        }

        @Test func `reads Feed after cmux restarted`() {
            #expect(needsBootstrap(gap: false, restarted: true, hasBootstrapped: true))
        }
    }

    struct LookupNeeded {
        @Test func `looks up every request before Feed was first read`() {
            #expect(needsLookup(Stamp(seq: 3, time: occurred), bootstrappedAt: nil))
        }

        @Test func `skips a request at the position Feed was read`() {
            #expect(!needsLookup(Stamp(seq: 10, time: occurred), bootstrappedAt: 10))
        }

        @Test func `looks up a request after the position Feed was read`() {
            #expect(needsLookup(Stamp(seq: 11, time: occurred), bootstrappedAt: 10))
        }
    }

    struct Restarts {
        let state = RadarState(sessions: [SessionID(sessionID): session()])

        @Test func `spots a new boot id`() {
            #expect(cmuxRestarted(state, nextSeq: 10, bootID: "boot-2", lastBootID: "boot-1"))
        }

        @Test func `continues the same boot even at an older position`() {
            #expect(!cmuxRestarted(state, nextSeq: 9, bootID: "boot-1", lastBootID: "boot-1"))
        }

        @Test func `without boot ids, spots a stream that went back to a position already applied`() {
            #expect(cmuxRestarted(state, nextSeq: 9, bootID: nil, lastBootID: nil))
        }

        @Test func `on the first ack, spots a stream behind the state by position`() {
            #expect(cmuxRestarted(state, nextSeq: 9, bootID: "boot-1", lastBootID: nil))
        }

        @Test func `without boot ids, continues a stream that moved on`() {
            #expect(!cmuxRestarted(state, nextSeq: 10, bootID: nil, lastBootID: nil))
        }
    }

    struct Connection {
        @Test func `is refused when cmux refuses`() {
            #expect(CmuxConnection(.refused("denied")) == .refused("denied"))
        }

        @Test func `is unavailable without a socket`() {
            #expect(CmuxConnection(.unavailable("no socket")) == .unavailable("no socket"))
        }

        @Test func `is reconnecting after a drop`() {
            #expect(CmuxConnection(.dropped("closed")) == .connecting)
        }
    }
}
