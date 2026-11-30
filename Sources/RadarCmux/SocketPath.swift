internal import Foundation

/// The files the running cmux writes its socket path to, most current first (cmux 0.64.22,
/// `SocketPathMarkerFiles` and `CmuxStateDirectory`): the state directory, the pre-0.64.20
/// Application Support mirror, then `/tmp`.
public func socketMarkerPaths(home: String) -> [String] {
    [
        "\(home)/.local/state/cmux/last-socket-path",
        "\(home)/Library/Application Support/cmux/last-socket-path",
        "/tmp/cmux-last-socket-path",
    ]
}

/// Where to connect: `CMUX_SOCKET_PATH` when set (as the cmux CLI does), else the first marker
/// file that names a path, else cmux's default stable socket.
///
/// - Parameter markerContents: the contents of `socketMarkerPaths(home:)`, in order; nil for a
///   file that couldn't be read.
public func resolveSocketPath(environment: [String: String], markerContents: [String?], home: String) -> String {
    if let fromEnvironment = nonEmpty(environment["CMUX_SOCKET_PATH"]) {
        return fromEnvironment
    }
    for contents in markerContents {
        if let path = nonEmpty(contents) {
            return path
        }
    }
    return "\(home)/.local/state/cmux/cmux.sock"
}

func nonEmpty(_ text: String?) -> String? {
    let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
}
