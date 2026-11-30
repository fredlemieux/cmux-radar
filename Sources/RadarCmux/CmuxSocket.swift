// The only I/O in RadarCmux: a thin Unix-socket shell around the pure request, reply and stream
// functions next to it. Excluded from mutation testing (scripts/mutate.sh), like other glue.
internal import Darwin
internal import Foundation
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

/// Talks to cmux over its Unix socket: one connection per call, plus one long-lived connection
/// for `events.stream`.
public struct CmuxClient: Sendable {
    public let socketPath: String

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    /// Sends `request` on a connection of its own and returns cmux's one-line response.
    public func call(_ request: CmuxRequest) async throws -> String {
        let path = socketPath
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try blockingCall(request, path: path) })
            }
        }
    }

    /// Event lines from just after `seq` (nil: live only). On a dropped connection it reports the
    /// problem, waits (`reconnectDelay`) and resumes after the last event it delivered. Runs
    /// until the stream is cancelled.
    public func events(startingAfter seq: UInt64?) -> AsyncStream<CmuxStreamUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: CmuxStreamUpdate.self)
        let loop = EventLoop(path: socketPath, initialSeq: seq, continuation: continuation)
        continuation.onTermination = { _ in loop.stop() }
        Thread.detachNewThread { loop.run() }
        return stream
    }
}

func blockingCall(_ request: CmuxRequest, path: String) throws(CmuxSocketError) -> String {
    let socket = try UnixSocket.open(path: path, receiveTimeout: 10)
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

/// The reconnecting `events.stream` reader. Runs on its own thread because reads block.
final class EventLoop: Sendable {
    private struct State {
        var stopped = false
        var socket: UnixSocket?
    }

    private let path: String
    private let initialSeq: UInt64?
    private let continuation: AsyncStream<CmuxStreamUpdate>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(path: String, initialSeq: UInt64?, continuation: AsyncStream<CmuxStreamUpdate>.Continuation) {
        self.path = path
        self.initialSeq = initialSeq
        self.continuation = continuation
    }

    func run() {
        var afterSeq = initialSeq
        var attempt = 0
        while !isStopped {
            let (problem, deliveredFrames) = streamOnce(afterSeq: &afterSeq)
            continuation.yield(.problem(problem))
            attempt = deliveredFrames ? 0 : attempt + 1
            Thread.sleep(forTimeInterval: reconnectDelay(attempt: attempt))
        }
        continuation.finish()
    }

    /// Unblocks a pending read; `run` returns after its current wait.
    func stop() {
        let socket = state.withLock { state in
            state.stopped = true
            return state.socket
        }
        socket?.shutdown()
    }

    private var isStopped: Bool {
        state.withLock(\.stopped)
    }

    /// One connection, read until it ends. Returns why it ended and whether any frame arrived.
    private func streamOnce(afterSeq: inout UInt64?) -> (CmuxProblem, Bool) {
        let socket: UnixSocket
        do {
            socket = try UnixSocket.open(path: path, receiveTimeout: 45)
        } catch {
            return (.unavailable(error.message), false)
        }
        state.withLock { $0.socket = socket }
        defer {
            state.withLock { $0.socket = nil }
            socket.close()
        }
        do {
            try socket.send(encodeRequest(eventsRequest(afterSeq: afterSeq), id: UUID().uuidString))
        } catch {
            return (.dropped(error.message), false)
        }
        return readFrames(socket, afterSeq: &afterSeq)
    }

    private func readFrames(_ socket: UnixSocket, afterSeq: inout UInt64?) -> (CmuxProblem, Bool) {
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
                    continuation.yield(.line(frame))
                    afterSeq = frameSeq(frame) ?? afterSeq
                    deliveredFrames = true
                }
            }
        }
        return (.dropped("cmux closed the event stream"), deliveredFrames)
    }
}

/// A connected Unix-domain stream socket. Every call blocks.
struct UnixSocket: Sendable {
    let descriptor: Int32

    static func open(path: String, receiveTimeout: Int) throws(CmuxSocketError) -> UnixSocket {
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw CmuxSocketError(message: posixMessage("Can't create a socket"))
        }
        let socket = UnixSocket(descriptor: descriptor)
        socket.configure(receiveTimeout: receiveTimeout)
        guard socket.connect(to: path) else {
            let error = CmuxSocketError(message: posixMessage("Can't connect to the cmux socket"))
            socket.close()
            throw error
        }
        return socket
    }

    /// No SIGPIPE when cmux has closed its end, and reads give up after `receiveTimeout` seconds
    /// (cmux sends a heartbeat well within the stream's timeout).
    private func configure(receiveTimeout: Int) {
        var noSignal: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: receiveTimeout, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    private func connect(to path: String) -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            errno = ENAMETOOLONG
            return false
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, length) }
        }
        return result == 0
    }

    func send(_ line: String) throws(CmuxSocketError) {
        var remaining = Array((line + "\n").utf8)[...]
        while !remaining.isEmpty {
            let written = remaining.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            guard written > 0 else {
                throw CmuxSocketError(message: posixMessage("Can't write to the cmux socket"))
            }
            remaining = remaining.dropFirst(written)
        }
    }

    /// The next bytes, or nil at end of stream, on error or on timeout.
    func receive() -> Data? {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let count = Darwin.read(descriptor, &buffer, buffer.count)
        guard count > 0 else {
            return nil
        }
        return Data(buffer[0 ..< count])
    }

    func shutdown() {
        Darwin.shutdown(descriptor, SHUT_RDWR)
    }

    func close() {
        Darwin.close(descriptor)
    }
}

func posixMessage(_ context: String) -> String {
    "\(context): \(String(cString: strerror(errno)))"
}
