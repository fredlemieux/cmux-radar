internal import Foundation
internal import RadarCore
internal import RadarUI

// Pure translation between RadarCore sessions and RadarUI's display-ready cards, both ways.

/// What the user did on a card, before it's checked against the session.
nonisolated enum CardIntent: Equatable, Sendable {
    case reply(String)
    /// A reply chip: the option number shown on it.
    case pick(Int)
    case allow
    case always
    case deny
    case jump
}

/// The action an intent asks for on `session`, or nil when the card no longer matches it: the
/// decision open now isn't the one the card showed (`shown`), or the decision has closed. Jump
/// is always fine.
nonisolated func sessionAction(for intent: CardIntent, on session: Session, shown requestID: String?) -> SessionAction? {
    guard intent == .jump || session.pending?.requestID == requestID else {
        return nil
    }
    var action = SessionAction?.none
    switch intent {
    case let .reply(text):
        action = .reply(text)
    case let .pick(number):
        action = pick(number, on: session)
    case .allow:
        action = approve(session.pending, scope: .once)
    case .always:
        action = approve(session.pending, scope: .always)
    case .deny:
        action = refuse(session.pending)
    case .jump:
        action = .jump
    }
    return action
}

/// A chip answers a single open question with that option. Without a question it types its
/// number, the way the agent's own numbered list asks to be answered. A chip a question doesn't
/// have (or one of several questions) does nothing.
nonisolated func pick(_ number: Int, on session: Session) -> SessionAction? {
    guard case let .question(requestID, questions)? = session.pending else {
        return .reply(String(number))
    }
    if answersWithChips(questions), let option = option(number, in: questions) {
        return .answer(choices: [[option.id]], requestID: requestID)
    }
    return nil
}

/// One chip can answer only a decision with one question. Several questions need an answer each,
/// which the card can't collect yet: those are answered in the terminal (Jump).
nonisolated func answersWithChips(_ questions: [Question]) -> Bool {
    questions.count == 1
}

/// Option `number` (from 1) of the first question.
nonisolated func option(_ number: Int, in questions: [Question]) -> QuestionOption? {
    let options = questions.first?.options ?? []
    let index = number - 1
    return options.indices.contains(index) ? options[index] : nil
}

/// Allow grants a permission or approves a plan. Plans have one approval, so Always approves too.
nonisolated func approve(_ pending: PendingDecision?, scope: PermissionScope) -> SessionAction? {
    var action = SessionAction?.none
    switch pending {
    case let .permission(requestID, _, _)?:
        action = .allow(scope, requestID: requestID)
    case let .plan(requestID, _)?:
        action = .approvePlan(requestID: requestID)
    case .question?, nil:
        action = nil
    }
    return action
}

nonisolated func refuse(_ pending: PendingDecision?) -> SessionAction? {
    var action = SessionAction?.none
    switch pending {
    case let .permission(requestID, _, _)?:
        action = .deny(message: nil, requestID: requestID)
    case let .plan(requestID, _)?:
        action = .rejectPlan(feedback: nil, requestID: requestID)
    case .question?, nil:
        action = nil
    }
    return action
}

/// Every session that isn't ended, as a card, in the order the list shows them: by urgency, then
/// oldest decision first, then by session id. Never dictionary order, which can change on any
/// insert and move a card under the pointer.
nonisolated func cardModels(
    _ state: RadarState,
    now: Date,
    home: String,
    policy: Policy = .standard,
    shownAt: [String: Date] = [:],
    movedAt: [String: Date] = [:],
    digests: [SessionID: ReplyDigest] = [:],
) -> [SessionCardModel] {
    var cards: [SessionCardModel] = []
    for session in state.sessions.values.sorted(by: isListedBefore) {
        let card = cardModel(
            session,
            now: now,
            home: home,
            policy: policy,
            shownAt: shownAt,
            movedAt: movedAt,
            digests: digests,
        )
        if let card {
            cards.append(card)
        }
    }
    return byUrgency(cards)
}

/// The list's urgency order (permission, waiting, working, idle), as RadarUI's `SessionList`
/// shows it. Stable, so the order within a status is kept.
nonisolated func byUrgency(_ cards: [SessionCardModel]) -> [SessionCardModel] {
    var ordered: [SessionCardModel] = []
    for status in [SessionStatus.permission, .waiting, .working, .idle] {
        for card in cards where card.status == status {
            ordered.append(card)
        }
    }
    return ordered
}

/// Oldest open decision first (sessions without one sort as oldest), then by session id.
nonisolated func isListedBefore(_ lhs: Session, _ rhs: Session) -> Bool {
    let lhsSince = lhs.pendingSince ?? .distantPast
    let rhsSince = rhs.pendingSince ?? .distantPast
    if lhsSince != rhsSince {
        return lhsSince < rhsSince
    }
    return lhs.id < rhs.id
}

/// A card's id is its session's, so focus and the Radar skin's blip stay put when a decision
/// opens; the decision a tap acts on is read when the tap lands (`RadarStore.tap`).
nonisolated func cardModel(
    _ session: Session,
    now: Date,
    home: String,
    policy: Policy,
    shownAt: [String: Date] = [:],
    movedAt: [String: Date] = [:],
    digests: [SessionID: ReplyDigest] = [:],
) -> SessionCardModel? {
    guard let status = cardStatus(session.state) else {
        return nil
    }
    let digest = digest(of: session, in: digests)
    return SessionCardModel(
        id: session.id.rawValue,
        name: session.title,
        location: displayPath(session.cwd, home: home),
        age: ageText(from: session.updatedAt, to: now),
        status: status,
        summary: summary(of: session, digest: digest),
        detail: detail(of: session, digest: digest),
        question: questionText(session.pending),
        replies: replies(for: session, digest: digest),
        repliesHaveShortcuts: repliesHaveShortcuts(for: session, digest: digest),
        permission: permission(for: session, now: now, policy: policy),
        canReply: canReply(session, now: now, policy: policy),
        armed: isArmed(session.pending?.requestID, shownAt: shownAt, now: now)
            && isSettled(session.id.rawValue, movedAt: movedAt, now: now),
    )
}

/// Questions show as a waiting card with chips; plans as a permission card. Ended sessions hide.
nonisolated func cardStatus(_ state: SessionState) -> SessionStatus? {
    var status = SessionStatus?.none
    switch state {
    case .working:
        status = .working
    case .waiting, .needsAnswer:
        status = .waiting
    case .needsPermission, .needsPlanApproval:
        status = .permission
    case .idle:
        status = .idle
    case .ended:
        status = nil
    }
    return status
}

/// The cwd with the home directory shown as `~`.
nonisolated func displayPath(_ cwd: String, home: String) -> String? {
    if cwd.isEmpty {
        return nil
    }
    if !home.isEmpty, cwd == home || cwd.hasPrefix(home + "/") {
        return "~" + cwd.dropFirst(home.count)
    }
    return cwd
}

/// "now", "3m", "2h", "4d".
nonisolated func ageText(from then: Date, to now: Date) -> String {
    let seconds = Int(now.timeIntervalSince(then))
    if seconds < 60 {
        return "now"
    }
    if seconds < 3600 {
        return "\(seconds / 60)m"
    }
    if seconds < 86400 {
        return "\(seconds / 3600)h"
    }
    return "\(seconds / 86400)d"
}

/// What the card says the session is at: the open permission or plan, else the end of the
/// agent's last reply (its digest: the summary line, the question near the end, or the last paragraph).
nonisolated func summary(of session: Session, digest: ReplyDigest?) -> String? {
    var text = String?.none
    switch session.pending {
    case let .permission(_, tool, _)?:
        text = tool.isEmpty ? "Asking for permission." : "Asking to use \(tool)."
    case .plan?:
        text = "Has a plan ready for approval."
    case .question?, nil:
        text = digest?.summary
    }
    return text
}

nonisolated func questionText(_ pending: PendingDecision?) -> String? {
    guard case let .question(_, questions)? = pending, !questions.isEmpty else {
        return nil
    }
    return questions.map(\.prompt).joined(separator: "\n")
}

/// The open question's options, else the numbered list the agent's last message ends with.
nonisolated func replies(for session: Session, digest: ReplyDigest?) -> [ReplyOption] {
    var options: [ReplyOption] = []
    if case let .question(_, questions)? = session.pending {
        for (offset, option) in (answersWithChips(questions) ? questions[0].options : []).enumerated() {
            options.append(ReplyOption(index: offset + 1, label: option.label))
        }
        return options
    }
    for suggestion in digest?.replies ?? [] {
        options.append(ReplyOption(index: suggestion.number, label: suggestion.label))
    }
    return options
}

/// The permission or plan to decide, with the time left to answer it from Radar.
nonisolated func permission(for session: Session, now: Date, policy: Policy) -> PermissionModel? {
    let expired = isPendingExpired(session, now: now, policy: policy)
    let left = timeLeft(session, now: now, policy: policy)
    var model = PermissionModel?.none
    switch session.pending {
    case let .permission(_, tool, input)?:
        model = PermissionModel(command: input.isEmpty ? tool : input, expiresIn: left, expired: expired)
    case let .plan(_, plan)?:
        model = PermissionModel(command: plan, expiresIn: left, expired: expired)
    case .question?, nil:
        model = nil
    }
    return model
}

/// "1:48 left" until Radar stops replying (Feed's timeout less the reply margin); nil when expired.
nonisolated func timeLeft(_ session: Session, now: Date, policy: Policy) -> String? {
    guard let since = session.pendingSince, !isPendingExpired(session, now: now, policy: policy) else {
        return nil
    }
    let remaining = Int((policy.pendingTimeout - policy.replyMargin - now.timeIntervalSince(since)).rounded(.up))
    return "\(remaining / 60):\(String(format: "%02d", remaining % 60)) left"
}

/// Chips answer a single open question until it expires; free text needs a session between
/// turns with a surface to type into.
nonisolated func canReply(_ session: Session, now: Date, policy: Policy) -> Bool {
    if case let .question(_, questions)? = session.pending {
        return answersWithChips(questions) && !isPendingExpired(session, now: now, policy: policy)
    }
    return isAllowed(.reply(""), on: session, now: now, policy: policy)
}
