internal import Darwin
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
/// socket, each path the marker files name, then cmux's fallbacks (`/tmp/cmux.sock`, the
/// user-scoped socket and its `/tmp` twin). The caller connects to the first that is a socket
/// owned by this user and accepts, so a stale marker, a stale file or a socket another user
/// planted in `/tmp` is skipped. Resolve it again for every connection: cmux may move.
///
/// - Parameter markerContents: the contents of `socketMarkerPaths(home:)`, in order; nil for a
///   file that couldn't be read.
public func socketCandidates(environment: [String: String], markerContents: [String?], home: String, userID: UInt32) -> [String] {
    if let fromEnvironment = nonEmpty(environment["CMUX_SOCKET_PATH"]) {
        return [fromEnvironment]
    }
    var paths: [String] = []
    let fallbacks = ["/tmp/cmux.sock", "\(home)/.local/state/cmux/cmux-\(userID).sock", "/tmp/cmux-\(userID).sock"]
    for path in ["\(home)/.local/state/cmux/cmux.sock"] + markerContents.compactMap(nonEmpty) + fallbacks where !paths.contains(path) {
        paths.append(path)
    }
    return paths
}

/// cmux's CLI only connects to a socket file the current user owns (`isOwnedSocketFile`).
func isOwnedSocket(mode: mode_t, owner: uid_t, user: uid_t) -> Bool {
    mode & S_IFMT == S_IFSOCK && owner == user
}

/// Why one candidate couldn't be used.
struct ConnectFailure: Equatable {
    let path: String
    let code: Int32
    let reason: String
}

/// The failure worth showing: the first that isn't a missing file (a refused connection, a
/// socket someone else owns, a permission problem), else the first.
func mostInformative(_ failures: [ConnectFailure]) -> String {
    let chosen = failures.first { $0.code != ENOENT } ?? failures.first
    return chosen.map { "\($0.path): \($0.reason)" } ?? "No cmux socket to connect to"
}

func nonEmpty(_ text: String?) -> String? {
    let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
}
