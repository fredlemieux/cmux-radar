// MUTATION-VERIFIED: killed 5/5 mutants on 2026-12-01 (SocketPath.swift)
import Darwin
@testable import RadarCmux
import Testing

private let home = "/home/tester"

enum SocketPathTests {
    struct Markers {
        @Test func `looks in the cmux state directory first`() {
            #expect(socketMarkerPaths(home: home).first == "/home/tester/.local/state/cmux/last-socket-path")
        }

        @Test func `falls back to the Application Support mirror, then tmp`() {
            #expect(socketMarkerPaths(home: home).dropFirst() == [
                "/home/tester/Library/Application Support/cmux/last-socket-path",
                "/tmp/cmux-last-socket-path",
            ])
        }
    }

    struct Candidates {
        @Test func `is only CMUX_SOCKET_PATH when it is set`() {
            let paths = socketCandidates(
                environment: ["CMUX_SOCKET_PATH": "/tmp/env.sock"],
                markerContents: ["/tmp/m.sock"],
                home: home,
                userID: 501,
            )
            #expect(paths == ["/tmp/env.sock"])
        }

        @Test func `ignores a blank CMUX_SOCKET_PATH`() {
            let paths = socketCandidates(environment: ["CMUX_SOCKET_PATH": " "], markerContents: [], home: home, userID: 501)
            #expect(paths.first == "/home/tester/.local/state/cmux/cmux.sock")
        }

        @Test func `tries the stable default, each marker, then cmux's fallbacks`() {
            let paths = socketCandidates(
                environment: [:],
                markerContents: [nil, "\n", "/tmp/b.sock\n", "/tmp/c.sock"],
                home: home,
                userID: 501,
            )
            #expect(paths == [
                "/home/tester/.local/state/cmux/cmux.sock",
                "/tmp/b.sock",
                "/tmp/c.sock",
                "/tmp/cmux.sock",
                "/home/tester/.local/state/cmux/cmux-501.sock",
                "/tmp/cmux-501.sock",
            ])
        }

        @Test func `lists a path once`() {
            let marker = "/home/tester/.local/state/cmux/cmux-501.sock"
            let paths = socketCandidates(environment: [:], markerContents: [marker, marker], home: home, userID: 501)
            #expect(paths.count { $0 == marker } == 1)
        }
    }

    struct Ownership {
        @Test func `accepts a socket the user owns`() {
            #expect(isOwnedSocket(mode: S_IFSOCK | 0o600, owner: 501, user: 501))
        }

        @Test func `refuses a socket another user owns`() {
            #expect(!isOwnedSocket(mode: S_IFSOCK | 0o777, owner: 502, user: 501))
        }

        @Test func `refuses a file that isn't a socket`() {
            #expect(!isOwnedSocket(mode: S_IFREG | 0o600, owner: 501, user: 501))
        }
    }

    struct Failures {
        @Test func `reports a refused connection over a missing file`() {
            let failures = [
                ConnectFailure(path: "/a.sock", code: ENOENT, reason: "No such file or directory"),
                ConnectFailure(path: "/b.sock", code: ECONNREFUSED, reason: "Connection refused"),
            ]
            #expect(mostInformative(failures) == "/b.sock: Connection refused")
        }

        @Test func `reports the first failure when every file is missing`() {
            let failures = [
                ConnectFailure(path: "/a.sock", code: ENOENT, reason: "No such file or directory"),
                ConnectFailure(path: "/b.sock", code: ENOENT, reason: "No such file or directory"),
            ]
            #expect(mostInformative(failures) == "/a.sock: No such file or directory")
        }

        @Test func `says so when there was nothing to try`() {
            #expect(mostInformative([]) == "No cmux socket to connect to")
        }
    }
}
