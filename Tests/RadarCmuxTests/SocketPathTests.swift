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

    struct Resolving {
        @Test func `prefers CMUX_SOCKET_PATH`() {
            let path = resolveSocketPath(environment: ["CMUX_SOCKET_PATH": "/tmp/env.sock"], markerContents: ["/tmp/m.sock"], home: home)
            #expect(path == "/tmp/env.sock")
        }

        @Test func `ignores a blank CMUX_SOCKET_PATH`() {
            let path = resolveSocketPath(environment: ["CMUX_SOCKET_PATH": " "], markerContents: ["/tmp/m.sock"], home: home)
            #expect(path == "/tmp/m.sock")
        }

        @Test func `takes the first marker that names a path`() {
            let path = resolveSocketPath(environment: [:], markerContents: [nil, "\n", "/tmp/b.sock\n", "/tmp/c.sock"], home: home)
            #expect(path == "/tmp/b.sock")
        }

        @Test func `falls back to the default stable socket`() {
            let path = resolveSocketPath(environment: [:], markerContents: [nil, nil], home: home)
            #expect(path == "/home/tester/.local/state/cmux/cmux.sock")
        }
    }
}
