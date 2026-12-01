public import Foundation
public import RadarCore

/// A Feed item the agent is blocked on, decoded from `feed.list`.
public struct FeedDecision: Equatable, Sendable {
    public let sessionID: SessionID
    public let cwd: String
    public let decision: PendingDecision
    /// When Feed received the decision (`created_at`), so a decision read at launch keeps the age
    /// it already has. Nil when cmux sent no readable time.
    public let createdAt: Date?

    public init(sessionID: SessionID, cwd: String, decision: PendingDecision, createdAt: Date? = nil) {
        self.sessionID = sessionID
        self.cwd = cwd
        self.decision = decision
        self.createdAt = createdAt
    }
}

/// Decodes the `result` object of a `feed.list` call, `{"items": [...]}` (not the whole
/// `{"ok": …, "result": …}` response), into the decisions it holds.
///
/// Telemetry items (prompts, tool use, stops), items without a request id and decisions that are
/// no longer pending are skipped, as is any item that doesn't decode. A response that isn't such an object
/// is `nil`, never an empty list: an empty list says Feed holds nothing, which closes every open
/// decision (`decisionsListed`).
public func decodeFeedList(_ data: Data) -> [FeedDecision]? {
    guard let list = try? JSONDecoder().decode(WireFeedList.self, from: data) else {
        return nil
    }
    return decisions(in: list)
}

/// The open decisions in a decoded Feed list.
func decisions(in list: WireFeedList) -> [FeedDecision] {
    var decisions: [FeedDecision] = []
    for entry in list.items {
        if let item = entry.value, let decision = feedDecision(item) {
            decisions.append(decision)
        }
    }
    return decisions
}

/// The bootstrap event for a `feed.list { pending_only: true }` read: the request ids Feed still
/// holds. The reducer closes any other open decision, so pass only a list that decoded.
public func decisionsListed(_ decisions: [FeedDecision], stamp: Stamp) -> RadarEvent {
    var requestIDs = Set<String>()
    for item in decisions {
        requestIDs.insert(item.decision.requestID)
    }
    return .decisionsListed(requestIDs: requestIDs, stamp: stamp)
}

/// Only a pending item is still open: `feed.list` without `pending_only` also returns `resolved`
/// and `expired` decisions, with their request ids.
func feedDecision(_ item: WireFeedItem) -> FeedDecision? {
    if item.status == "pending", let requestID = item.requestID, let sessionID = item.workstreamID, let decision = pendingDecision(
        item,
        requestID: requestID,
    ) {
        return FeedDecision(
            sessionID: SessionID(sessionID),
            cwd: item.cwd ?? "",
            decision: decision,
            createdAt: item.createdAt.flatMap(cmuxDate),
        )
    }
    return nil
}

func pendingDecision(_ item: WireFeedItem, requestID: String) -> PendingDecision? {
    switch item.kind {
    case "permissionRequest":
        .permission(requestID: requestID, tool: item.toolName ?? "", input: commandText(item.toolInput))
    case "question":
        .question(requestID: requestID, questions: questions(item))
    case "exitPlan":
        .plan(requestID: requestID, plan: planText(item.plan))
    default:
        nil
    }
}

/// What a permission request wants to run: the `command` of a shell tool, else the raw input.
func commandText(_ toolInput: String?) -> String {
    inputField("command", of: toolInput) ?? toolInput ?? ""
}

/// cmux stores ExitPlanMode's whole tool input in `plan`; the plan is its `plan` field. Past 8,000
/// characters cmux cuts the text and appends `...`, which no longer parses, so it is kept as sent.
func planText(_ plan: String?) -> String {
    inputField("plan", of: plan) ?? plan ?? ""
}

/// A string field of the tool input, which cmux sends as a JSON-encoded string.
func inputField(_ key: String, of toolInput: String?) -> String? {
    if let toolInput, case let .text(value)? = decodeJSON([String: WireInputValue].self, from: toolInput)?[key] {
        return value
    }
    return nil
}

/// The questions asked; older items carry a single `question_prompt` instead of `questions`.
func questions(_ item: WireFeedItem) -> [Question] {
    var result: [Question] = []
    for question in item.questions ?? [] {
        result.append(Question(
            prompt: question.prompt ?? "",
            options: options(question.options),
            id: question.id ?? "",
            multiSelect: question.multiSelect?.isSet == true,
        ))
    }
    if result.isEmpty, let prompt = item.questionPrompt {
        result.append(Question(
            prompt: prompt,
            options: options(item.questionOptions),
            multiSelect: item.questionMultiSelect?.isSet == true,
        ))
    }
    return result
}

/// cmux always sends an option's id and label; like cmux's own store, a missing label falls back
/// to the id, and a missing id to the label.
func options(_ wire: [WireOption]?) -> [QuestionOption] {
    var result: [QuestionOption] = []
    for option in wire ?? [] {
        let label = option.label ?? option.id ?? ""
        result.append(QuestionOption(id: option.id ?? label, label: label))
    }
    return result
}
