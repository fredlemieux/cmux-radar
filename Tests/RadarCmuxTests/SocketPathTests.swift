// MUTATION-VERIFIED: killed 1/1 mutants on 2026-12-01 (SocketPath.swift)
import RadarCmux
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

        @Test func `tries the stable default, then each marker, then the user-scoped socket`() {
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
                "/home/tester/.local/state/cmux/cmux-501.sock",
            ])
        }

        @Test func `lists a path once`() {
            let marker = "/home/tester/.local/state/cmux/cmux-501.sock"
            let paths = socketCandidates(environment: [:], markerContents: [marker, marker], home: home, userID: 501)
            #expect(paths == ["/home/tester/.local/state/cmux/cmux.sock", marker])
        }
    }
}
