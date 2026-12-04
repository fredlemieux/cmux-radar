internal import Foundation

/// A JSON value in a cmux request's params. Only the shapes Radar sends.
public enum CmuxValue: Equatable, Sendable, Encodable {
    case string(String)
    case bool(Bool)
    case number(UInt64)
    case strings([String])

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value):
            try container.encode(value)
        case let .bool(value):
            try container.encode(value)
        case let .number(value):
            try container.encode(value)
        case let .strings(value):
            try container.encode(value)
        }
    }
}

/// One cmux socket call: `{"id", "method", "params"}` on a single line (cmux's v2 protocol).
public struct CmuxRequest: Equatable, Sendable {
    public let method: String
    public let params: [String: CmuxValue]

    public init(method: String, params: [String: CmuxValue] = [:]) {
        self.method = method
        self.params = params
    }
}

struct WireRequest: Encodable {
    let id: String
    let method: String
    let params: [String: CmuxValue]
}

/// The request as the one line cmux reads (without the trailing newline). Keys are sorted, so the
/// same request always encodes the same way.
public func encodeRequest(_ request: CmuxRequest, id: String) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let wire = WireRequest(id: id, method: request.method, params: request.params)
    let data = (try? encoder.encode(wire)) ?? Data()
    return String(bytes: data, encoding: .utf8) ?? ""
}

/// `events.stream` from just after `afterSeq` (cmux replays what it still holds), or live only
/// when `nil`. Only the categories Radar decodes: agent hooks and Feed.
public func eventsRequest(afterSeq: UInt64?) -> CmuxRequest {
    var params: [String: CmuxValue] = [
        "include_heartbeats": .bool(true),
        "categories": .strings(["agent", "feed"]),
    ]
    if let afterSeq {
        params["after_seq"] = .number(afterSeq)
    }
    return CmuxRequest(method: "events.stream", params: params)
}

/// `feed.list` of the decisions Feed still holds.
public func feedListRequest() -> CmuxRequest {
    CmuxRequest(method: "feed.list", params: ["pending_only": .bool(true)])
}

/// `system.tree` of every window, for the tab titles (`decodeSystemTreeReply`). Without
/// `all_windows` cmux lists only the focused window.
public func systemTreeRequest() -> CmuxRequest {
    CmuxRequest(method: "system.tree", params: ["all_windows": .bool(true)])
}
