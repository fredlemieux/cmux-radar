// The blocking socket calls under CmuxSocket.swift. I/O glue, excluded from mutation testing
// (scripts/mutate.sh); its choices (ownership, which failure to report) are pure functions in
// SocketPath.swift.
internal import Darwin
internal import Foundation

/// A connected Unix-domain stream socket. Every call blocks.
struct UnixSocket: Sendable {
    let descriptor: Int32

    /// The first of `paths` that is a socket this user owns and accepts a connection.
    static func open(paths: [String], receiveTimeout: Int) throws(CmuxSocketError) -> UnixSocket {
        var failures: [ConnectFailure] = []
        for path in paths {
            do {
                try checkOwnership(path)
                return try open(path: path, receiveTimeout: receiveTimeout)
            } catch {
                failures.append(ConnectFailure(path: path, code: errno, reason: error.message))
            }
        }
        throw CmuxSocketError(message: mostInformative(failures))
    }

    /// Refuses anything but a socket owned by this user, as the cmux CLI does. Sets `errno`.
    private static func checkOwnership(_ path: String) throws(CmuxSocketError) {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            throw CmuxSocketError(message: String(cString: strerror(errno)))
        }
        guard isOwnedSocket(mode: info.st_mode, owner: info.st_uid, user: getuid()) else {
            errno = EACCES
            throw CmuxSocketError(message: "not a socket owned by this user")
        }
    }

    static func open(path: String, receiveTimeout: Int) throws(CmuxSocketError) -> UnixSocket {
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw CmuxSocketError(message: posixMessage("Can't create a socket"))
        }
        let socket = UnixSocket(descriptor: descriptor)
        socket.configure(receiveTimeout: receiveTimeout)
        guard socket.connect(to: path) else {
            let code = errno
            let error = CmuxSocketError(message: String(cString: strerror(code)))
            socket.close()
            errno = code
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
