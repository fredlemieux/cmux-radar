// MUTATION-VERIFIED: killed 3/3 mutants on 2026-12-01 (FeedItems.swift; Wire*.swift have no operators Muter mutates, so the fixtures carry the weight)
import Foundation
@testable import RadarCmux
import RadarCore
import Testing

/// A `feed.list` response holding `items`, encoded the way cmux sends it.
private func feedList(_ items: [[String: Any?]]) -> Data {
    Data(json(["items": items]).utf8)
}

/// One `feed.list` item, shaped like cmux 0.64.22's `FeedSocketEncoding.itemDict`
/// (Sources/Feed/FeedCoordinator.swift). Kind-specific keys come in `extra`.
private func item(_ kind: String, requestID: String? = permissionRequestID, extra: [String: Any?] = [:]) -> [String: Any?] {
    var item: [String: Any?] = [
        "id": "DDDDDDDD-0000-0000-0000-000000000004",
        "workstream_id": sessionID,
        "source": "claude",
        "kind": kind,
        "created_at": "2026-11-24T10:00:00Z",
        "updated_at": "2026-11-24T10:00:00Z",
        "cwd": cwd,
        "title": "Bash",
        "status": "pending",
        "request_id": requestID,
    ]
    item.merge(extra) { _, new in new }
    return item
}

private func decision(_ item: [String: Any?]) -> PendingDecision? {
    decodeFeedList(feedList([item]))?.first?.decision
}

enum FeedItemsTests {
    struct PermissionRequest {
        @Test func `takes the command of a shell tool`() {
            let request = item(
                "permissionRequest",
                extra: ["tool_name": "Bash", "tool_input": json(["command": "pnpm db:migrate", "timeout": 60])],
            )
            #expect(decision(request) == .permission(requestID: permissionRequestID, tool: "Bash", input: "pnpm db:migrate"))
        }

        @Test func `keeps the raw input of other tools`() {
            let input = json(["file_path": "/Users/dev/code/api/README.md"])
            let request = item("permissionRequest", extra: ["tool_name": "Write", "tool_input": input])
            #expect(decision(request) == .permission(requestID: permissionRequestID, tool: "Write", input: input))
        }

        @Test func `keeps input that isn't JSON`() {
            let request = item("permissionRequest", extra: ["tool_name": "Bash", "tool_input": "ls -la"])
            #expect(decision(request) == .permission(requestID: permissionRequestID, tool: "Bash", input: "ls -la"))
        }

        @Test func `has an empty tool and input when cmux sends neither`() {
            #expect(decision(item("permissionRequest")) == .permission(requestID: permissionRequestID, tool: "", input: ""))
        }

        @Test func `belongs to its workstream`() {
            let decoded = decodeFeedList(feedList([item("permissionRequest")]))?.first
            #expect(decoded?.sessionID == SessionID(sessionID))
        }

        @Test func `keeps its working directory`() {
            #expect(decodeFeedList(feedList([item("permissionRequest")]))?.first?.cwd == cwd)
        }
    }

    /// `FeedSocketEncoding.questionDict`: cmux gives a question without an id `q<n>` and an option
    /// without one `opt<n>`, counted per question (`WorkstreamStore.makeQuestion`). Claude's
    /// AskUserQuestion sends neither.
    struct QuestionItems {
        private let rollout: [[String: Any?]] = [
            ["id": "opt0", "label": "Feature flag", "description": "Ship dark"],
            ["id": "opt1", "label": "Everyone"],
        ]
        private let docs: [[String: Any?]] = [["id": "opt0", "label": "README"], ["id": "opt1", "label": "CHANGELOG"]]
        private let requestID = DecisionHook.question.requestID

        private func questionItem() -> [String: Any?] {
            item("question", requestID: requestID, extra: [
                "title": "AskUserQuestion",
                "questions": [
                    ["id": "q0", "multi_select": false, "header": "Rollout", "prompt": "How should it ship?", "options": rollout],
                    ["id": "q1", "multi_select": true, "header": "Docs", "prompt": "Which docs change?", "options": docs],
                ],
                "question_prompt": "How should it ship?",
                "question_multi_select": false,
                "question_options": rollout,
            ])
        }

        private func questions(_ item: [String: Any?]) -> [Question] {
            if case let .question(_, questions)? = decision(item) {
                return questions
            }
            return []
        }

        @Test func `reads every question asked`() {
            #expect(questions(questionItem()).map(\.prompt) == ["How should it ship?", "Which docs change?"])
        }

        @Test func `keeps each question's id`() {
            #expect(questions(questionItem()).map(\.id) == ["q0", "q1"])
        }

        @Test func `knows a multiple-choice question from a single-choice one`() {
            #expect(questions(questionItem()).map(\.multiSelect) == [false, true])
        }

        @Test func `keeps cmux's option ids and labels`() {
            let expected = [QuestionOption(id: "opt0", label: "README"), QuestionOption(id: "opt1", label: "CHANGELOG")]
            #expect(questions(questionItem()).last?.options == expected)
        }

        @Test func `belongs to its request`() {
            #expect(decision(questionItem())?.requestID == requestID)
        }

        /// cmux 0.64.22 sends `questions` alongside `question_prompt`; this pins the decoder's
        /// fallback for an item without it, not a 0.64.22 shape.
        @Test func `falls back to the single prompt`() {
            let legacy = item("question", extra: [
                "question_prompt": "How should it ship?",
                "question_multi_select": true,
                "question_options": rollout,
            ])
            let options = [QuestionOption(id: "opt0", label: "Feature flag"), QuestionOption(id: "opt1", label: "Everyone")]
            #expect(questions(legacy) == [Question(prompt: "How should it ship?", options: options, multiSelect: true)])
        }

        /// Not a 0.64.22 shape (it always sends a label): the decoder's tolerance for one.
        @Test func `an option without a label is labelled by its id`() {
            let request = item("question", extra: ["questions": [["id": "q0", "prompt": "Ship?", "options": [["id": "opt0"]]]]])
            #expect(questions(request).first?.options == [QuestionOption(id: "opt0", label: "opt0")])
        }

        @Test func `has no questions when cmux sends none`() {
            #expect(decision(item("question")) == .question(requestID: permissionRequestID, questions: []))
        }
    }

    /// cmux stores ExitPlanMode's whole tool input, as JSON text, in the item's `plan`, cut to 8,000
    /// characters (`FeedSocketEncoding.itemDict`, `WorkstreamStore.decode`).
    struct ExitPlan {
        private func planItem(_ plan: String?, truncated: Bool = false) -> [String: Any?] {
            var extra: [String: Any?] = ["title": "ExitPlanMode", "plan": plan, "plan_summary": "1. Migrate", "default_mode": "manual"]
            if truncated {
                extra["plan_truncated"] = true
            }
            return item("exitPlan", requestID: DecisionHook.plan.requestID, extra: extra)
        }

        @Test func `takes the plan from the tool input cmux stored`() {
            let decoded = decision(planItem(json(["plan": "1. Migrate\n2. Backfill"])))
            #expect(decoded == .plan(requestID: DecisionHook.plan.requestID, plan: "1. Migrate\n2. Backfill"))
        }

        @Test func `keeps a truncated plan as the text cmux sent`() {
            let cut = String(json(["plan": "1. Migrate\n2. Backfill"]).prefix(20)) + "..."
            #expect(decision(planItem(cut, truncated: true)) == .plan(requestID: DecisionHook.plan.requestID, plan: cut))
        }

        @Test func `keeps tool input without a text plan as is`() {
            let input = json(["plan": 3])
            #expect(decision(planItem(input)) == .plan(requestID: DecisionHook.plan.requestID, plan: input))
        }

        @Test func `has an empty plan when cmux sends none`() {
            #expect(decision(planItem(nil)) == .plan(requestID: DecisionHook.plan.requestID, plan: ""))
        }
    }

    struct CreatedAt {
        @Test func `keeps when Feed created the decision`() {
            let decoded = decodeFeedList(feedList([item("permissionRequest")]))?.first
            #expect(decoded?.createdAt == Date(timeIntervalSince1970: 1_795_514_400))
        }

        @Test func `has no creation time when cmux sends an unreadable one`() {
            let decoded = decodeFeedList(feedList([item("permissionRequest", extra: ["created_at": "yesterday"])]))?.first
            #expect(decoded?.createdAt == nil)
        }
    }

    struct Skipped {
        @Test func `telemetry items are skipped`() {
            #expect(decodeFeedList(feedList([item("toolUse", requestID: nil), item("stop", requestID: nil)])) == [])
        }

        @Test func `a decision kind without a request id is skipped`() {
            #expect(decodeFeedList(feedList([item("permissionRequest", requestID: nil)])) == [])
        }

        @Test func `an unknown kind with a request id is skipped`() {
            #expect(decodeFeedList(feedList([item("toolResult")])) == [])
        }

        @Test func `an item without a workstream is skipped`() {
            #expect(decodeFeedList(feedList([item("permissionRequest", extra: ["workstream_id": nil])])) == [])
        }

        /// `feed.list` without `pending_only` also returns past decisions (`FeedSocketEncoding.itemDict`).
        @Test func `a decision the user already made is skipped`() {
            let decided = item("permissionRequest", extra: [
                "status": "resolved",
                "decision": DecisionHook.permission.decision(),
                "resolved_at": "2026-11-24T10:00:05Z",
            ])
            #expect(decodeFeedList(feedList([decided])) == [])
        }

        @Test func `a decision Feed stopped waiting on is skipped`() {
            let expired = item("permissionRequest", extra: ["status": "expired", "resolved_at": "2026-11-24T10:02:00Z"])
            #expect(decodeFeedList(feedList([expired])) == [])
        }

        @Test func `only decision items are kept`() {
            let list = feedList([item("stop", requestID: nil), item("permissionRequest"), item("toolUse", requestID: nil)])
            #expect(decodeFeedList(list)?.count == 1)
        }
    }

    /// An unreadable response must not look like an empty Feed: `decisionsListed([])` closes every
    /// open decision.
    struct Unreadable {
        @Test func `an empty Feed has no decisions`() {
            #expect(decodeFeedList(feedList([])) == [])
        }

        @Test func `a response without items is unreadable`() {
            #expect(decodeFeedList(Data("{}".utf8)) == nil)
        }

        @Test func `the whole call response is unreadable`() {
            let response = json(["ok": true, "result": ["items": [Any?]()] as [String: Any?]])
            #expect(decodeFeedList(Data(response.utf8)) == nil)
        }

        @Test func `text that isn't JSON is unreadable`() {
            #expect(decodeFeedList(Data("not json".utf8)) == nil)
        }

        @Test func `an item that doesn't decode is skipped and the rest kept`() {
            let broken = item("permissionRequest", requestID: "claude-broken", extra: ["kind": 7])
            #expect(decodeFeedList(feedList([broken, item("permissionRequest")]))?.map(\.decision.requestID) == [permissionRequestID])
        }

        @Test func `an item that isn't an object is skipped and the rest kept`() {
            let list = Data(#"{"items":["oops",\#(json(item("permissionRequest")))]}"#.utf8)
            #expect(decodeFeedList(list)?.count == 1)
        }
    }

    struct DecisionsListed {
        @Test func `lists every request id Feed holds`() {
            let other = "\(sessionID)-PermissionRequest-AskUserQuestion-1764000000001"
            let decisions = decodeFeedList(feedList([item("permissionRequest"), item("question", requestID: other)])) ?? []
            #expect(decisionsListed(decisions, stamp: fixtureStamp) == .decisionsListed(
                requestIDs: [permissionRequestID, other],
                stamp: fixtureStamp,
            ))
        }

        @Test func `an empty Feed lists nothing`() {
            #expect(decisionsListed([], stamp: fixtureStamp) == .decisionsListed(requestIDs: [], stamp: fixtureStamp))
        }
    }
}
