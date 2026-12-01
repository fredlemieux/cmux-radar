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

/// Where to try connecting, in order, like the cmux CLI's resolver for the stable app
/// (`CLISocketPathResolver`): `CMUX_SOCKET_PATH` alone when set; otherwise the stable default
/// socket, each path the marker files name, then the user-scoped socket cmux falls back to when
/// the default is taken. The caller connects to the first that accepts, so a stale marker or
/// socket file is skipped. Resolve it again for every connection: cmux may move.
///
/// - Parameter markerContents: the contents of `socketMarkerPaths(home:)`, in order; nil for a
///   file that couldn't be read.
public func socketCandidates(environment: [String: String], markerContents: [String?], home: String, userID: UInt32) -> [String] {
    if let fromEnvironment = nonEmpty(environment["CMUX_SOCKET_PATH"]) {
        return [fromEnvironment]
    }
    var paths = ["\(home)/.local/state/cmux/cmux.sock"]
    for contents in markerContents {
        if let path = nonEmpty(contents), !paths.contains(path) {
            paths.append(path)
        }
    }
    let userScoped = "\(home)/.local/state/cmux/cmux-\(userID).sock"
    if !paths.contains(userScoped) {
        paths.append(userScoped)
    }
    return paths
}

func nonEmpty(_ text: String?) -> String? {
    let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
}
