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
    var drafts: [String: String] = [:]

    @ObservationIgnored private let client: any CmuxTransport
    @ObservationIgnored private let home: String
    /// The stream position Feed was last read at; nil until a read succeeds for this cmux boot.
    @ObservationIgnored private var bootstrappedAt: UInt64?
    /// Sessions with an answer on its way: a second tap waits for it rather than typing twice.
    @ObservationIgnored private var sending: Set<SessionID> = []
    @ObservationIgnored private var lastBootID: String?
    @ObservationIgnored private var oldConnection: CmuxConnection?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private let log = Logger(subsystem: "cmux-radar", category: "store")

    init(client: any CmuxTransport, home: String) {
        self.client = client
        self.home = home
    }

    var cards: [SessionCardModel] {
        cardModels(state, now: now, home: home)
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
                try? await Task.sleep(for: .seconds(1))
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
        now = Date()
        apply(.tick(now))
    }

    private func apply(_ event: RadarEvent) {
        state = reduce(state, event)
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
            bootstrappedAt = nil
        }
        let hasBootstrapped = bootstrappedAt != nil
        guard needsBootstrap(gap: gap, restarted: restarted, hasBootstrapped: hasBootstrapped), let listed = await feedList() else {
            return
        }
        let stamp = Stamp(seq: bootstrapSeq(nextSeq: nextSeq), time: Date())
        bootstrappedAt = stamp.seq
        for event in bootstrapEvents(listed, stamp: stamp) {
            apply(event)
        }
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

    private func tap(_ intent: CardIntent, on cardID: String) {
        Task { await perform(intent, on: cardID) }
    }

    /// Re-checks the action against the session as it is now, then sends it. One answer per
    /// session at a time: the state only moves on when cmux's event comes back, so a second tap
    /// would pass the check and type or answer twice.
    func perform(_ intent: CardIntent, on cardID: String) async {
        let card = cardRef(cardID)
        guard let session = state.sessions[card.sessionID],
              let action = sessionAction(for: intent, on: session, shown: card.requestID)
        else {
            notice = "That card changed before the answer was sent."
            return
        }
        guard isAllowed(action, on: session, now: Date()) else {
            notice = refusalNotice(for: action)
            return
        }
        guard !sending.contains(session.id) else {
            notice = "Still sending the last answer to this session."
            return
        }
        sending.insert(session.id)
        defer { sending.remove(session.id) }
        notice = nil
        if case .reply = action, let card = cardModel(session, now: now, home: home, policy: .standard) {
            drafts[draftKey(for: card)] = nil
        }
        if action == .jump {
            openCmux()
        }
        await send(cmuxRequests(for: action, on: session))
    }

    /// Sends `requests` in order, stopping at the first cmux doesn't accept. A Feed reply's `ok`
    /// only means cmux took it: cmux 0.64.22 answers `delivered: true` even when Feed has stopped
    /// waiting, so an answer after the timeout is lost. The countdown (from Feed's `created_at`)
    /// and the reply margin are what keep answers inside the window.
    private func send(_ requests: [CmuxRequest]) async {
        for request in requests {
            let reply: CmuxReply
            do {
                reply = try await decodeReply(client.call(request))
            } catch {
                reply = .failed(code: "socket", message: String(describing: error))
            }
            if reply != .success {
                log.error("\(request.method, privacy: .public) failed: \(String(describing: reply), privacy: .public)")
                notice = "cmux didn't accept \(request.method): \(String(describing: reply))"
                return
            }
        }
    }
}

/// Why an action wasn't sent, for the notice line.
nonisolated func refusalNotice(for action: SessionAction) -> String {
    if case .reply = action {
        return "Radar only types into a session that is waiting and has a terminal tab to type into."
    }
    return "This decision is no longer open, or Feed has stopped waiting for it. Jump to the tab to answer it there."
}
