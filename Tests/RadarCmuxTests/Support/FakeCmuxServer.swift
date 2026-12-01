// MUTATION-VERIFIED: n/a: test support
import Darwin
import Foundation
import os

/// A stand-in for cmux's socket: accepts one connection per scripted reply, records the request
/// line it reads, writes the scripted lines, then closes that connection.
final class FakeCmuxServer: Sendable {
    let path: String
    private let listener: Int32
    private let requests = Requests()

    /// `connections[i]` is what the i-th connection answers, one string per line.
    init(connections: [[String]]) {
        path = NSTemporaryDirectory() + "radar-\(UUID().uuidString.prefix(8)).sock"
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        listener = descriptor
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        _ = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, length) }
        }
        listen(descriptor, 4)
        let requests = requests
        Thread.detachNewThread {
            for lines in connections {
                serve(listener: descriptor, lines: lines, requests: requests)
            }
        }
    }

    /// The request lines received so far, in order.
    var received: [String] {
        requests.all
    }

    deinit {
        close(listener)
        unlink(path)
    }
}

private func serve(listener: Int32, lines: [String], requests: Requests) {
    let client = accept(listener, nil, nil)
    guard client >= 0 else {
        return
    }
    requests.append(readLine(client))
    for line in lines {
        let data = Array((line + "\n").utf8)
        _ = data.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
    }
    close(client)
}

private func readLine(_ descriptor: Int32) -> String {
    var bytes: [UInt8] = []
    var byte: UInt8 = 0
    while read(descriptor, &byte, 1) == 1, byte != 0x0A {
        bytes.append(byte)
    }
    return String(bytes: bytes, encoding: .utf8) ?? ""
}

private final class Requests: Sendable {
    private let lines = OSAllocatedUnfairLock<[String]>(initialState: [])

    var all: [String] {
        lines.withLock(\.self)
    }

    func append(_ line: String) {
        lines.withLock { $0.append(line) }
    }
}
