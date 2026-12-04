// MUTATION-VERIFIED: n/a: test doubles for the store
import Foundation
import os
@testable import RadarApp
import RadarCmux
import RadarCore
import Testing

/// A stand-in for cmux: answers each method with a scripted line and records every call.
final class FakeTransport: CmuxTransport {
    private let replies: OSAllocatedUnfairLock<[String: [String]]>
    private let sent = OSAllocatedUnfairLock<[CmuxRequest]>(initialState: [])
    /// The first call to one of these methods waits at its gate before answering.
    private let gates: OSAllocatedUnfairLock<[String: Gate]>

    /// `replies[method]` answers that method's calls in turn; the last one repeats.
    init(replies: [String: [String]], gates: [String: Gate] = [:]) {
        self.replies = OSAllocatedUnfairLock(initialState: replies)
        self.gates = OSAllocatedUnfairLock(initialState: gates)
    }

    var requests: [CmuxRequest] {
        sent.withLock(\.self)
    }

    func count(_ method: String) -> Int {
        requests.filter { $0.method == method }.count
    }

    func call(_ request: CmuxRequest) async throws -> String {
        sent.withLock { $0.append(request) }
        await Task.yield()
        if let gate = gates.withLock({ $0.removeValue(forKey: request.method) }) {
            await gate.pass()
        }
        return replies.withLock { replies in
            let queue = replies[request.method] ?? [#"{"ok":true,"result":{}}"#]
            replies[request.method] = queue.count > 1 ? Array(queue.dropFirst()) : queue
            return queue.first ?? ""
        }
    }

    func events(startingAfter _: UInt64?) -> AsyncStream<CmuxStreamUpdate> {
        AsyncStream { $0.finish() }
    }
}

/// Holds a call until the test opens it, and tells the test when the call has arrived.
///
/// The gate runs the work that should reach it (`run`), so `arrival` can tell "not yet" from
/// "never": if the work finishes without reaching the gate, `arrival` records an issue and returns,
/// and the test fails by name instead of hanging. No clock is involved, so a busy main actor (the
/// snapshot tests share it on CI) slows the test down but never fails it.
final class Gate: Sendable {
    private enum Signal {
        case arrived
        case finished
    }

    private let signals = AsyncStream<Signal>.makeStream()
    private let releases = AsyncStream<Void>.makeStream()

    /// Called by the fake: reports arrival, then waits to be let through.
    func pass() async {
        signals.continuation.yield(.arrived)
        for await _ in releases.stream {
            return
        }
    }

    /// Starts the work that should reach the gate.
    @MainActor
    func run(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let signals = signals.continuation
        return Task { @MainActor in
            await work()
            signals.yield(.finished)
        }
    }

    /// Waits for the call to arrive, or for `run`'s work to finish without it.
    func arrival() async {
        for await signal in signals.stream {
            if signal == .finished {
                Issue.record("the gated call never arrived")
            }
            return
        }
    }

    func open() {
        releases.continuation.yield()
    }
}

/// A stand-in for cmux's state file and the transcripts. Each path answers with its own scripted
/// texts in turn (the last repeats), so a mix-up between sessions shows on the cards.
final class FakeStateReader: CmuxStateReader {
    private let paths: [SessionID: String]?
    private let texts: OSAllocatedUnfairLock<[String: [TranscriptText]]>
    private let reads = OSAllocatedUnfairLock<[String]>(initialState: [])
    private let pathReads = OSAllocatedUnfairLock(initialState: 0)
    /// When set, the first transcript read waits at it (after taking its answer).
    private let gate: Gate?
    /// What the agent checks answer, in turn (the last repeats); no real process is ever looked at.
    private let checks: OSAllocatedUnfairLock<[AgentCheck]>
    private let agentChecks = OSAllocatedUnfairLock<[String]>(initialState: [])
    /// When set, the first agent check waits at it (after taking its answer).
    private let checkGate: Gate?

    init(
        paths: [SessionID: String]? = [:],
        transcripts: [String: [TranscriptText]] = [:],
        gate: Gate? = nil,
        agent checks: [AgentCheck] = [.running],
        checkGate: Gate? = nil,
    ) {
        self.paths = paths
        texts = OSAllocatedUnfairLock(initialState: transcripts)
        self.gate = gate
        self.checks = OSAllocatedUnfairLock(initialState: checks)
        self.checkGate = checkGate
    }

    /// Each agent check, as `session in surface`, in order.
    var checkedAgents: [String] {
        agentChecks.withLock(\.self)
    }

    func agentCheck(_ id: SessionID, typingInto surfaceID: String) async -> AgentCheck {
        let first = agentChecks.withLock { checked in
            checked.append("\(id) in \(surfaceID)")
            return checked.count == 1
        }
        let answer = checks.withLock { checks in
            let answer = checks.first ?? .unconfirmed
            checks = checks.count > 1 ? Array(checks.dropFirst()) : checks
            return answer
        }
        if first, let checkGate {
            await checkGate.pass()
        }
        return answer
    }

    /// The paths of every transcript read, in order.
    var transcriptReads: [String] {
        reads.withLock(\.self)
    }

    /// How many times the state file was read.
    var stateFileReads: Int {
        pathReads.withLock(\.self)
    }

    func transcriptPaths() async -> [SessionID: String]? {
        pathReads.withLock { $0 += 1 }
        return paths
    }

    func transcriptText(at path: String) async -> TranscriptText? {
        let first = reads.withLock { reads in
            reads.append(path)
            return reads.count == 1
        }
        let text = texts.withLock { texts in
            let queue = texts[path] ?? []
            texts[path] = queue.count > 1 ? Array(queue.dropFirst()) : queue
            return queue.first
        }
        if first, let gate {
            await gate.pass()
        }
        return text
    }
}
