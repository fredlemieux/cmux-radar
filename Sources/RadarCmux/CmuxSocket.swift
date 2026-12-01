// The only I/O in RadarCmux: a thin Unix-socket shell around the pure request, reply and stream
// functions next to it. Excluded from mutation testing (scripts/mutate.sh), like other glue.
internal import Darwin
public import Foundation
internal import os

/// A socket call that couldn't be made or answered.
public struct CmuxSocketError: Error, Equatable, Sendable {
    public let message: String
}

/// Something the event stream produced.
public enum CmuxStreamUpdate: Equatable, Sendable {
    /// An ack, event or heartbeat line, for `decodeFrame`.
    case line(String)
    /// The connection failed or ended; the stream reconnects by itself.
    case problem(CmuxProblem)
}

/// What the app needs from cmux: calls, and the event stream. `CmuxClient` talks to the real
/// socket; tests use a fake.
public protocol CmuxTransport: Sendable {
    /// Sends `request` and returns cmux's one-line response.
    func call(_ request: CmuxRequest) async throws -> String
    /// Event lines from just after `seq` (nil: live only), reconnecting until cancelled.
    func events(startingAfter seq: UInt64?) -> AsyncStream<CmuxStreamUpdate>
}

/// Talks to cmux over its Unix socket: one connection per call, plus one long-lived connection
/// for `events.stream`.
public struct CmuxClient: CmuxTransport {
    /// The paths to try, in order, read again for every connection (`socketCandidates`).
    let socketPaths: @Sendable () -> [String]
    let delay: @Sendable (Int) -> TimeInterval

    public init(
        socketPaths: @escaping @Sendable () -> [String],
        reconnectDelay delay: @escaping @Sendable (Int) -> TimeInterval = reconnectDelay(attempt:),
    ) {
        self.socketPaths = socketPaths
        self.delay = delay
    }

    public init(socketPath: String) {
        self.init(socketPaths: { [socketPath] })
    }

    public func call(_ request: CmuxRequest) async throws -> String {
        let paths = socketPaths
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try blockingCall(request, paths: paths()) })
            }
        }
    }

    /// On a dropped connection it reports the problem, waits (`reconnectDelay`) and resumes after
    /// the last event it delivered; after a cmux restart it reads the new stream from the start.
    public func events(startingAfter seq: UInt64?) -> AsyncStream<CmuxStreamUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: CmuxStreamUpdate.self)
        let loop = EventLoop(paths: socketPaths, delay: delay, initialSeq: seq, continuation: continuation)
        continuation.onTermination = { _ in loop.stop() }
        Thread.detachNewThread { loop.run() }
        return stream
    }
}

func blockingCall(_ request: CmuxRequest, paths: [String]) throws(CmuxSocketError) -> String {
    let socket = try UnixSocket.open(paths: paths, receiveTimeout: 10)
    defer { socket.close() }
    try socket.send(encodeRequest(request, id: UUID().uuidString))
    var buffer = LineBuffer()
    while let chunk = socket.receive() {
        if let line = buffer.append(chunk).first {
            return line
        }
    }
    throw CmuxSocketError(message: "cmux closed the connection without replying")
}

/// Where to resume the stream: after the last event delivered, in the cmux process last seen.
struct StreamPosition {
    var afterSeq: UInt64?
    var bootID: String?
}

/// The reconnecting `events.stream` reader. Runs on its own thread because reads block.
final class EventLoop: Sendable {
    private struct State {
        var stopped = false
        var socket: UnixSocket?
    }

    private let paths: @Sendable () -> [String]
    private let delay: @Sendable (Int) -> TimeInterval
    private let initialSeq: UInt64?
    private let continuation: AsyncStream<CmuxStreamUpdate>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(
        paths: @escaping @Sendable () -> [String],
        delay: @escaping @Sendable (Int) -> TimeInterval,
        initialSeq: UInt64?,
        continuation: AsyncStream<CmuxStreamUpdate>.Continuation,
    ) {
        self.paths = paths
        self.delay = delay
        self.initialSeq = initialSeq
        self.continuation = continuation
    }

    func run() {
        var position = StreamPosition(afterSeq: initialSeq)
        var attempt = 0
        while !isStopped {
            let (problem, deliveredFrames) = streamOnce(&position)
            continuation.yield(.problem(problem))
            attempt = deliveredFrames ? 0 : attempt + 1
            Thread.sleep(forTimeInterval: delay(attempt))
        }
        continuation.finish()
    }

    /// Unblocks a pending read; `run` returns after its current wait. The shutdown happens under
    /// the lock, so it can't reach a descriptor `streamOnce` has already closed.
    func stop() {
        state.withLock { state in
            state.stopped = true
            state.socket?.shutdown()
        }
    }

    private var isStopped: Bool {
        state.withLock(\.stopped)
    }

    /// One connection, read until it ends. Returns why it ended and whether any frame arrived.
    private func streamOnce(_ position: inout StreamPosition) -> (CmuxProblem, Bool) {
        let socket: UnixSocket
        do {
            socket = try UnixSocket.open(paths: paths(), receiveTimeout: 45)
        } catch {
            return (.unavailable(error.message), false)
        }
        defer { release(socket) }
        guard adopt(socket) else {
            return (.dropped("stopped"), false)
        }
        do {
            try socket.send(encodeRequest(eventsRequest(afterSeq: position.afterSeq), id: UUID().uuidString))
        } catch {
            return (.dropped(error.message), false)
        }
        return readFrames(socket, position: &position)
    }

    /// Hands the socket to `stop`, unless the loop was stopped while it connected.
    private func adopt(_ socket: UnixSocket) -> Bool {
        state.withLock { state in
            state.socket = socket
            return !state.stopped
        }
    }

    private func release(_ socket: UnixSocket) {
        state.withLock { $0.socket = nil }
        socket.close()
    }

    private func readFrames(_ socket: UnixSocket, position: inout StreamPosition) -> (CmuxProblem, Bool) {
        var buffer = LineBuffer()
        var deliveredFrames = false
        while let chunk = socket.receive() {
            for line in buffer.append(chunk) {
                switch classifyStreamLine(line) {
                case let .refused(message):
                    return (.refused(message), false)
                case let .failed(message):
                    return (.dropped(message), deliveredFrames)
                case let .frame(frame):
                    if restarted(frame, position: &position) {
                        return (.dropped("cmux restarted; reading its stream from the start"), true)
                    }
                    continuation.yield(.line(frame))
                    position.afterSeq = frameSeq(frame) ?? position.afterSeq
                    deliveredFrames = true
                }
            }
        }
        return (.dropped("cmux closed the event stream"), deliveredFrames)
    }

    /// An ack from a restarted cmux: its replay starts from a position the new process never
    /// reached, so its first events would be lost. Reconnect from the start instead.
    private func restarted(_ frame: String, position: inout StreamPosition) -> Bool {
        guard let resume = ackResume(frame, lastBootID: position.bootID, afterSeq: position.afterSeq) else {
            return false
        }
        position.bootID = resume.bootID ?? position.bootID
        if resume.fromStart {
            position.afterSeq = 0
        }
        return resume.fromStart
    }
}
