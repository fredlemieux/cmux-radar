public import Foundation

/// What cmux answered to one call.
public enum CmuxReply: Equatable, Sendable {
    case success
    /// cmux won't take calls from Radar: its socket control mode only admits processes started
    /// inside cmux (the default), or wants a password. The message is cmux's own.
    case refused(String)
    case failed(code: String, message: String)
}

/// Why the connection to cmux isn't usable right now.
public enum CmuxProblem: Equatable, Sendable {
    /// No socket to connect to: cmux isn't running, or the socket moved.
    case unavailable(String)
    /// cmux refused Radar (see `CmuxReply.refused`).
    case refused(String)
    /// The connection worked, then ended. Radar reconnects and resumes.
    case dropped(String)
}

/// A line read from an `events.stream` connection.
public enum StreamLine: Equatable, Sendable {
    /// An ack, event or heartbeat frame, for `decodeFrame`.
    case frame(String)
    case refused(String)
    /// cmux ended the stream with an error frame (e.g. a slow consumer).
    case failed(String)
}

/// cmux answers a client it won't serve with a plain-text `ERROR: …` line before the JSON
/// protocol starts, then closes the connection. Any such line answering a JSON request is a
/// refusal; the text is localised, so it isn't matched.
func isPlainTextRefusal(_ line: String) -> Bool {
    line.hasPrefix("ERROR:")
}

func refusalMessage(_ line: String) -> String {
    String(line.dropFirst("ERROR:".count)).trimmingCharacters(in: .whitespaces)
}

struct WireReply: Decodable {
    /// cmux's `ok`; a reply without it didn't succeed.
    let succeeded: Bool
    let error: WireError?

    enum CodingKeys: String, CodingKey {
        case succeeded = "ok"
        case error
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        succeeded = try container.decodeIfPresent(Bool.self, forKey: .succeeded) ?? false
        error = try container.decodeIfPresent(WireError.self, forKey: .error)
    }
}

struct WireError: Decodable {
    let code: String?
    let message: String?
}

/// The fields every stream line shares: the frame type, the event's position, cmux's error.
struct WireStreamLine: Decodable {
    let type: String?
    let seq: UInt64?
    let error: WireError?
}

/// Decodes `T` from one line, or nil when it isn't JSON of that shape.
func decodeLine<T: Decodable>(_: T.Type, from line: String) -> T? {
    try? JSONDecoder().decode(T.self, from: Data(line.utf8))
}

/// Decodes the one-line response to a call. Never throws.
public func decodeReply(_ line: String) -> CmuxReply {
    if isPlainTextRefusal(line) {
        return .refused(refusalMessage(line))
    }
    guard let reply = decodeLine(WireReply.self, from: line) else {
        return .failed(code: "invalid_response", message: String(line.prefix(200)))
    }
    if reply.succeeded {
        return .success
    }
    return failure(reply.error)
}

/// Password mode answers JSON calls with `auth_required`; Radar has no password, so that is a refusal.
func failure(_ error: WireError?) -> CmuxReply {
    let code = error?.code ?? "error"
    let message = error?.message ?? "cmux reported an error"
    if code == "auth_required" {
        return .refused(message)
    }
    return .failed(code: code, message: message)
}

/// The decisions in a `feed.list` response, or nil when the call failed. The `result` object is
/// handed to `decodeFeedList` as is, so the Feed item format is decoded in one place only.
public func decodeFeedListReply(_ line: String) -> [FeedDecision]? {
    guard let result = resultObject(line) else {
        return nil
    }
    return decodeFeedList(result)
}

/// The `result` of a successful call, re-encoded as JSON; nil for a failure or a non-object.
func resultObject(_ line: String) -> Data? {
    let reply = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    guard reply?["ok"] as? Bool == true, let result = reply?["result"] as? [String: Any] else {
        return nil
    }
    return try? JSONSerialization.data(withJSONObject: result)
}

/// Sorts a stream line into a frame, a refusal or cmux's error frame.
public func classifyStreamLine(_ line: String) -> StreamLine {
    if isPlainTextRefusal(line) {
        return .refused(refusalMessage(line))
    }
    if let frame = decodeLine(WireStreamLine.self, from: line), frame.type == "error" {
        return .failed(frame.error?.message ?? "cmux ended the event stream")
    }
    return .frame(line)
}

/// The stream position of an event frame; nil for acks, heartbeats and anything unreadable.
public func frameSeq(_ line: String) -> UInt64? {
    guard let frame = decodeLine(WireStreamLine.self, from: line), frame.type == "event" else {
        return nil
    }
    return frame.seq
}

/// How long to wait before reconnecting: 1, 2, 4, then 8 seconds.
public func reconnectDelay(attempt: Int) -> TimeInterval {
    let doublings = min(max(attempt, 0), 3)
    return TimeInterval(1 << doublings)
}
