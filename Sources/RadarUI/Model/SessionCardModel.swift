/// Everything a session card shows, already formatted for display (docs/design/components.md §3).
public nonisolated struct SessionCardModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let location: String?
    public let age: String
    public let status: SessionStatus
    public let summary: String?
    /// The agent's whole reply, readable, shown when the summary is expanded. Empty: nothing to expand.
    public let detail: [DetailBlock]
    public let question: String?
    public let replies: [ReplyOption]
    /// Whether ⌘1–9 may send these chips. False for chips inferred from a list under a closing
    /// question: the list may be a report, so they need a click, where the label is seen.
    public let repliesHaveShortcuts: Bool
    public let permission: PermissionModel?
    public let progress: Double?
    public let canReply: Bool
    /// False for a moment after a new decision appears: its buttons, chips and reply are shown
    /// disabled, so a click aimed at the previous card can't land on the new one.
    public let armed: Bool

    public init(
        id: String,
        name: String,
        location: String? = nil,
        age: String,
        status: SessionStatus,
        summary: String? = nil,
        detail: [DetailBlock] = [],
        question: String? = nil,
        replies: [ReplyOption] = [],
        repliesHaveShortcuts: Bool = true,
        permission: PermissionModel? = nil,
        progress: Double? = nil,
        canReply: Bool = true,
        armed: Bool = true,
    ) {
        self.id = id
        self.name = name
        self.location = location
        self.age = age
        self.status = status
        self.summary = summary
        self.detail = detail
        self.question = question
        self.replies = replies
        self.repliesHaveShortcuts = repliesHaveShortcuts
        self.permission = permission
        self.progress = progress
        self.canReply = canReply
        self.armed = armed
    }
}

/// A run of prose, or a block of code shown as written in monospace.
public nonisolated struct DetailBlock: Equatable, Sendable {
    public let text: String
    public let isCode: Bool

    public init(_ text: String, isCode: Bool = false) {
        self.text = text
        self.isCode = isCode
    }
}

/// A one-tap quick reply. `index` is what gets sent ("1"), `label` what's shown.
public nonisolated struct ReplyOption: Identifiable, Equatable, Sendable {
    public let index: Int
    public let label: String
    public let detail: String?

    public init(index: Int, label: String, detail: String? = nil) {
        self.index = index
        self.label = label
        self.detail = detail
    }

    public var id: Int {
        index
    }
}

/// A blocked tool call waiting for Allow / Always / Deny.
public nonisolated struct PermissionModel: Equatable, Sendable {
    public let command: String
    /// "1:48 left"; `nil` when there's no deadline. Expired requests set `expired`.
    public let expiresIn: String?
    public let expired: Bool

    public init(command: String, expiresIn: String? = nil, expired: Bool = false) {
        self.command = command
        self.expiresIn = expiresIn
        self.expired = expired
    }
}

/// Counts per status, for the header line and the menu bar icon.
public nonisolated struct StatusSummary: Equatable, Sendable {
    public let waiting: Int
    public let permission: Int
    public let working: Int
    public let idle: Int

    public init(waiting: Int = 0, permission: Int = 0, working: Int = 0, idle: Int = 0) {
        self.waiting = waiting
        self.permission = permission
        self.working = working
        self.idle = idle
    }

    /// Counted in a loop rather than in `count(where:)` closures: Muter 17 can't compile a
    /// mutant inside a closure of this nonisolated type in a main-actor module.
    public init(_ sessions: [SessionCardModel]) {
        var counts: [SessionStatus: Int] = [:]
        for session in sessions {
            counts[session.status, default: 0] += 1
        }
        self.init(
            waiting: counts[.waiting] ?? 0,
            permission: counts[.permission] ?? 0,
            working: counts[.working] ?? 0,
            idle: counts[.idle] ?? 0,
        )
    }

    /// Sessions that need the user: waiting plus permission.
    public var needingYou: Int {
        waiting + permission
    }
}
