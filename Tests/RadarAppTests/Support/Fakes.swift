// MUTATION-VERIFIED: n/a: test doubles for the store
import Foundation
import os
@testable import RadarApp
import RadarCmux

/// A stand-in for cmux: answers each method with a scripted line and records every call.
final class FakeTransport: CmuxTransport {
    private let replies: OSAllocatedUnfairLock<[String: [String]]>
    private let sent = OSAllocatedUnfairLock<[CmuxRequest]>(initialState: [])

    /// `replies[method]` answers that method's calls in turn; the last one repeats.
    init(replies: [String: [String]]) {
        self.replies = OSAllocatedUnfairLock(initialState: replies)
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

/// A stand-in for cmux's state files and the transcripts: scripted contents, and a count of reads.
final class FakeStateReader: CmuxStateReader {
    private let sessionsFile: String?
    /// `tails[bytes]` answers a tail read of that many bytes.
    private let tails: [Int: FileTail]
    private let reads = OSAllocatedUnfairLock<[Int]>(initialState: [])

    init(hookSessions: String? = nil, tails: [Int: FileTail] = [:]) {
        sessionsFile = hookSessions
        self.tails = tails
    }

    /// The byte counts of every tail read, in order.
    var tailReads: [Int] {
        reads.withLock(\.self)
    }

    func hookSessions() async -> String? {
        sessionsFile
    }

    func tail(of _: String, bytes: Int) async -> FileTail? {
        reads.withLock { $0.append(bytes) }
        return tails[bytes]
    }
}
