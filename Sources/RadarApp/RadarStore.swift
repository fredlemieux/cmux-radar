internal import AppKit
internal import Foundation
internal import Observation
internal import os
internal import RadarCmux
internal import RadarCore
internal import RadarUI

/// The live app state: reads cmux's event stream into the reducer and sends the user's answers
/// back. Every decision is a pure function in RadarCmux or `CardMapping`; this class only does the
/// I/O and keeps the result on the main actor for SwiftUI.
@Observable
final class RadarStore {
    private(set) var state = RadarState()
    private(set) var connection = CmuxConnection.connecting {
        didSet { logConnection() }
    }

    private(set) var now = Date()
    /// The last thing that went wrong with an answer, shown under the popover until the next one.
    private(set) var notice: String?
    /// When each open decision first appeared (`noteShown`); a card is inert until it is armed.
    private(set) var shownAt: [String: Date] = [:]
    /// When each card last changed place in the list (`noteMoves`); it is inert until settled.
    private(set) var movedAt: [String: Date] = [:]
    @ObservationIgnored private var order: [String] = []
    var drafts: [String: String] = [:]

    @ObservationIgnored let client: any CmuxTransport
    @ObservationIgnored private let home: String
    /// cmux's state file and the transcripts, for the text the stream redacts (`RadarStore+Text`).
    @ObservationIgnored let files: any CmuxStateReader
    /// How long a text read waits for more events, so a burst is read once.
    @ObservationIgnored let textDelay: Duration
    /// Sessions waiting for a text read, the timer that starts the next pass, and whether a pass
    /// is running (one at a time).
    @ObservationIgnored var unresolvedText: Set<SessionID> = []
    @ObservationIgnored var textTask: Task<Void, Never>?
    @ObservationIgnored var resolvingText = false
    /// Sessions the state file didn't list at their last read; bootstrap and gaps skip them.
    @ObservationIgnored var untrackedText: Set<SessionID> = []
    /// The stream position Feed was last read at; nil until a read succeeds for this cmux boot.
    @ObservationIgnored private var bootstrappedAt: UInt64?
    /// The last answer sent to each session, until cmux reports back (`isLocked`).
    @ObservationIgnored private var locks: [SessionID: SendLock] = [:]
    @ObservationIgnored private let clock: () -> Date
    /// Brings cmux to the front on Jump. Injected so tests never activate the real app.
    @ObservationIgnored private let activateCmux: @MainActor () -> Void
    @ObservationIgnored private var lastBootID: String?
    @ObservationIgnored private var oldConnection: CmuxConnection?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private let log = Logger(subsystem: "cmux-radar", category: "store")

    init(
        client: any CmuxTransport,
        home: String,
        files: (any CmuxStateReader)? = nil,
        textDelay: Duration = .milliseconds(500),
        activateCmux: @escaping @MainActor () -> Void,
        clock: @escaping () -> Date = Date.init,
    ) {
        self.activateCmux = activateCmux
        self.client = client
        self.home = home
        self.files = files ?? DiskStateReader(home: home)
        self.textDelay = textDelay
        self.clock = clock
    }

    var cards: [SessionCardModel] {
        cardModels(state, now: now, home: home, shownAt: shownAt, movedAt: movedAt)
    }

    /// Starts reading cmux and ticking the clock. Replays what cmux still holds (from seq 0), so
    /// recently active sessions appear straight away.
    func start() {
        let stream = client.events(startingAfter: 0)
        tasks.append(Task { [weak self] in
            for await update in stream {
                await self?.handle(update)
            }
        })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                // Often enough that a new decision's controls arm soon after `armingDelay`.
                try? await Task.sleep(for: .milliseconds(250))
            }
        })
    }

    var actions: SessionActions {
        SessionActions(
            reply: { [weak self] id, text in self?.tap(.reply(text), on: id) },
            pick: { [weak self] id, option in self?.tap(.pick(option.index), on: id) },
            allow: { [weak self] id in self?.tap(.allow, on: id) },
            always: { [weak self] id in self?.tap(.always, on: id) },
            deny: { [weak self] id in self?.tap(.deny, on: id) },
            jump: { [weak self] id in self?.tap(.jump, on: id) },
        )
    }

    /// One log line per change, so `log stream --predicate 'subsystem == "cmux-radar"'` shows
    /// whether Radar got in (README, Troubleshooting).
    private func logConnection() {
        if connection != oldConnection {
            log.notice("connection: \(String(describing: self.connection), privacy: .public)")
            oldConnection = connection
        }
    }

    private func tick() {
        now = clock()
        apply(.tick(now))
    }

    func apply(_ event: RadarEvent) {
        let before = state
        state = reduce(state, event)
        queueText(sessionsNeedingText(after: event, from: before, to: state))
        shownAt = noteShown(state, in: shownAt, now: clock())
        let newOrder = cardModels(state, now: now, home: home).map(\.id)
        movedAt = noteMoves(newOrder, previous: order, movedAt: movedAt, now: clock())
        order = newOrder
    }

    func handle(_ update: CmuxStreamUpdate) async {
        switch update {
        case let .problem(problem):
            log.notice("cmux stream: \(String(describing: problem), privacy: .public)")
            connection = CmuxConnection(problem)
        case let .line(line):
            await handle(decodeFrame(line))
        }
    }

    private func handle(_ signal: CmuxSignal) async {
        switch signal {
        case let .event(event):
            apply(event)
        case let .decisionPending(context, requestID, _, stamp):
            await lookUp(context, requestID: requestID, stamp: stamp)
        case let .resumed(gap, nextSeq, bootID):
            await resumed(gap: gap, nextSeq: nextSeq, bootID: bootID)
        case .ignored:
            break
        }
    }

    /// The stream redacts the decision's text; Feed has it.
    private func lookUp(_ context: SessionContext, requestID: String, stamp: Stamp) async {
        guard needsLookup(stamp, bootstrappedAt: bootstrappedAt) else {
            return
        }
        let listed = await feedList() ?? []
        if let event = decisionEvent(context, requestID: requestID, stamp: stamp, listed: listed) {
            apply(event)
        }
    }

    /// A restart (new boot id) is handled like a gap, after starting from an empty state.
    private func resumed(gap: Bool, nextSeq: UInt64, bootID: String?) async {
        connection = .connected
        let restarted = cmuxRestarted(state, nextSeq: nextSeq, bootID: bootID, lastBootID: lastBootID)
        lastBootID = bootID ?? lastBootID
        if restarted {
            log.notice("cmux restarted: starting over")
            state = RadarState()
            shownAt = [:]
            movedAt = [:]
            order = []
            locks = [:]
            bootstrappedAt = nil
        }
        let hasBootstrapped = bootstrappedAt != nil
        guard needsBootstrap(gap: gap, restarted: restarted, hasBootstrapped: hasBootstrapped), let listed = await feedList() else {
            return
        }
        let stamp = Stamp(seq: bootstrapSeq(nextSeq: nextSeq), time: clock())
        bootstrappedAt = stamp.seq
        for event in bootstrapEvents(listed, stamp: stamp) {
            apply(event)
        }
        // Text and titles may have changed unseen, as decisions may have (docs/SPEC.md §3, step 5).
        queueText(liveSessionIDs(state).subtracting(untrackedText))
    }

    /// Feed's open decisions, or nil when they couldn't be read. Nil never closes anything: an
    /// empty list would tell the reducer Feed holds nothing.
    private func feedList() async -> [FeedDecision]? {
        let line: String
        do {
            line = try await client.call(feedListRequest())
        } catch {
            log.error("feed.list failed, keeping open decisions: \(String(describing: error), privacy: .public)")
            return nil
        }
        let listed = decodeFeedListReply(line)
        if listed == nil {
            log.error("feed.list unreadable, keeping open decisions: \(String(describing: decodeReply(line)), privacy: .public)")
        }
        return listed
    }
}

// Answering: the checks before a send, and the send itself.
extension RadarStore {
    /// Reads the decision on the card as the tap lands, before any later event can replace it.
    private func tap(_ intent: CardIntent, on cardID: String) {
        let shown = state.sessions[SessionID(cardID)]?.pending?.requestID
        Task { await perform(intent, on: cardID, shown: shown) }
    }

    /// Re-checks the action against the session as it is now, then sends it.
    func perform(_ intent: CardIntent, on cardID: String, shown: String?) async {
        let now = clock()
        guard let session = state.sessions[SessionID(cardID)], let action = checkedAction(intent, on: session, shown: shown, at: now) else {
            return
        }
        notice = nil
        if case .reply = action, let card = cardModel(session, now: now, home: home, policy: .standard) {
            drafts[draftKey(for: card)] = nil
        }
        if action == .jump {
            activateCmux()
            await send(cmuxRequests(for: action, on: session))
            return
        }
        let lock = SendLock(since: now, lastSeq: session.lastSeq, requestID: session.pending?.requestID, sending: true)
        locks[session.id] = lock
        let outcome = await send(cmuxRequests(for: action, on: session))
        locks[session.id] = outcome == .nothingSent ? nil : SendLock(
            since: clock(),
            lastSeq: lock.lastSeq,
            requestID: lock.requestID,
            sending: false,
        )
        if outcome == .partlySent {
            notice = "The text reached the tab but Enter didn't. Press Enter there instead of sending it again."
        }
    }

    /// The action to send, or nil with the reason in `notice`. Jump is never held back.
    private func checkedAction(_ intent: CardIntent, on session: Session, shown: String?, at now: Date) -> SessionAction? {
        guard let action = sessionAction(for: intent, on: session, shown: shown) else {
            notice = "That card changed before the answer was sent."
            return nil
        }
        guard action == .jump || isArmed(session.pending?.requestID, shownAt: shownAt, now: now) else {
            notice = "A new request just arrived. Check it first."
            return nil
        }
        guard action == .jump || isSettled(session.id.rawValue, movedAt: movedAt, now: now) else {
            notice = "The list just changed. Check the card first."
            return nil
        }
        guard isAllowed(action, on: session, now: now) else {
            notice = refusalNotice(for: action)
            return nil
        }
        guard action == .jump || !isLocked(locks[session.id], on: session, now: now) else {
            notice = "Still waiting for cmux to take the last answer to this session."
            return nil
        }
        return action
    }

    /// Sends `requests` in order, stopping at the first cmux doesn't accept. A Feed reply's `ok`
    /// only means cmux took it: cmux 0.64.22 answers `delivered: true` even when Feed has stopped
    /// waiting, so an answer after the timeout is lost. The countdown (from Feed's `created_at`)
    /// and the reply margin are what keep answers inside the window.
    @discardableResult
    private func send(_ requests: [CmuxRequest]) async -> SendOutcome {
        for (index, request) in requests.enumerated() {
            let reply: CmuxReply
            do {
                reply = try await decodeReply(client.call(request))
            } catch {
                reply = .failed(code: "socket", message: String(describing: error))
            }
            if reply != .success {
                log.error("\(request.method, privacy: .public) failed: \(String(describing: reply), privacy: .public)")
                notice = "cmux didn't accept \(request.method): \(String(describing: reply))"
                return sendOutcome(failedAt: index)
            }
        }
        return sendOutcome(failedAt: nil)
    }
}

/// Why an action wasn't sent, for the notice line.
nonisolated func refusalNotice(for action: SessionAction) -> String {
    if case .reply = action {
        return "Radar only types into a session that is waiting and has a terminal tab to type into."
    }
    return "This decision is no longer open, or Feed has stopped waiting for it. Jump to the tab to answer it there."
}
