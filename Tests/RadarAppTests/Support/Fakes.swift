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

/// Holds a read until the test opens it, and tells the test when the read has arrived. Both waits
/// give up after `limit`, recording an issue, so a read that never comes fails the test by name
/// instead of hanging it (and a mutant that stops the read is caught within seconds).
final class Gate: Sendable {
    private let arrivals = AsyncStream<Void>.makeStream()
    private let releases = AsyncStream<Void>.makeStream()
    private let limit: Duration

    init(limit: Duration = .seconds(5)) {
        self.limit = limit
    }

    /// Called by the fake: reports arrival, then waits to be let through.
    func pass() async {
        arrivals.continuation.yield()
        await first(of: releases.stream, or: "the test never opened the gate")
    }

    func arrival() async {
        await first(of: arrivals.stream, or: "the gated read never arrived")
    }

    private func first(of stream: AsyncStream<Void>, or failure: Comment) async {
        let limit = limit
        let arrived = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in stream {
                    return true
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if !arrived {
            Issue.record(failure)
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

    init(
        paths: [SessionID: String]? = [:],
        transcripts: [String: [TranscriptText]] = [:],
        gate: Gate? = nil,
        agent checks: [AgentCheck] = [.running],
    ) {
        self.paths = paths
        texts = OSAllocatedUnfairLock(initialState: transcripts)
        self.gate = gate
        self.checks = OSAllocatedUnfairLock(initialState: checks)
    }

    /// Each agent check, as `session in surface`, in order.
    var checkedAgents: [String] {
        agentChecks.withLock(\.self)
    }

    func agentCheck(_ id: SessionID, typingInto surfaceID: String) async -> AgentCheck {
        agentChecks.withLock { $0.append("\(id) in \(surfaceID)") }
        return checks.withLock { checks in
            let answer = checks.first ?? .unconfirmed
            checks = checks.count > 1 ? Array(checks.dropFirst()) : checks
            return answer
        }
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
