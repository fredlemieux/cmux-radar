public import Foundation

/// What cmux answered to one call.
public enum CmuxReply: Equatable, Sendable {
    case success
    /// cmux won't take calls from Radar: its socket control mode only admits processes started
    /// inside cmux (the default), or wants a password. The message is cmux's own.
    case refused(String)
    case failed(code: String, message: String)
}

/// cmux's answer to a surface call whose tab is gone. In cmux 0.64.22 a surface id the workspace
/// no longer holds reads as "Surface is not a terminal" (`invalid_params`), or `not_found` when
/// the workspace went too (TerminalController.swift:5466, `surface.send_text`). The message is
/// cmux's English literal for that version; a browser surface gets the same answer.
public func isClosedTab(_ reply: CmuxReply) -> Bool {
    guard case let .failed(code, message) = reply else {
        return false
    }
    let notATerminal = code == "invalid_params" && message == "Surface is not a terminal"
    return code == "not_found" || notATerminal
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

/// The Feed list in a `feed.list` response's `result`.
struct WireFeedListReply: Decodable {
    let result: WireFeedList?
}

/// The decisions in a `feed.list` response, or nil when the call failed or the result isn't a
/// Feed list. The items go through the same `decisions(in:)` as `decodeFeedList`.
public func decodeFeedListReply(_ line: String) -> [FeedDecision]? {
    guard decodeLine(WireReply.self, from: line)?.succeeded == true,
          let list = decodeLine(WireFeedListReply.self, from: line)?.result
    else {
        return nil
    }
    return decisions(in: list)
}

/// Sorts a stream line into a frame, a refusal or a failure. Besides plain-text refusals and
/// cmux's `type: "error"` frame, a JSON call reply carrying an error can answer the subscription:
/// password mode sends `auth_required` that way and keeps the connection open.
public func classifyStreamLine(_ line: String) -> StreamLine {
    if isPlainTextRefusal(line) {
        return .refused(refusalMessage(line))
    }
    guard let frame = decodeLine(WireStreamLine.self, from: line), let error = frame.error else {
        return .frame(line)
    }
    if frame.type == "error" {
        return .failed(error.message ?? "cmux ended the event stream")
    }
    return streamLine(failure(error))
}

func streamLine(_ reply: CmuxReply) -> StreamLine {
    if case let .refused(message) = reply {
        return .refused(message)
    }
    if case let .failed(_, message) = reply {
        return .failed(message)
    }
    return .failed("cmux reported an error")
}

/// The stream position of an event frame; nil for acks, heartbeats and anything unreadable.
public func frameSeq(_ line: String) -> UInt64? {
    guard let frame = decodeLine(WireStreamLine.self, from: line), frame.type == "event" else {
        return nil
    }
    return frame.seq
}

struct WireAck: Decodable {
    let type: String?
    let bootID: String?
    let resume: WireAckResume?

    enum CodingKeys: String, CodingKey {
        case type, resume
        case bootID = "boot_id"
    }
}

struct WireAckResume: Decodable {
    let nextSeq: UInt64?

    enum CodingKeys: String, CodingKey {
        case nextSeq = "next_seq"
    }
}

/// Where a subscription resumed, read from its ack.
public struct AckResume: Equatable, Sendable {
    public let bootID: String?
    /// cmux restarted since the last ack: its stream numbers start again, so the position asked
    /// for is from the old process and cmux replays nothing. Read the new stream from the start.
    public let fromStart: Bool
}

/// The resume an ack line reports, or nil for any other line. A new boot id is a restart; so is
/// a position past the stream's end (cmux's "newer than this process" gap) when there are no
/// boot ids to compare.
public func ackResume(_ line: String, lastBootID: String?, afterSeq: UInt64?) -> AckResume? {
    guard let ack = decodeLine(WireAck.self, from: line), ack.type == "ack" else {
        return nil
    }
    let after = afterSeq ?? 0
    let pastEnd = after > 0 && after >= (ack.resume?.nextSeq ?? 0)
    return AckResume(bootID: ack.bootID, fromStart: isNewBoot(ack.bootID, after: lastBootID) || pastEnd)
}

func isNewBoot(_ bootID: String?, after lastBootID: String?) -> Bool {
    if let bootID, let lastBootID {
        return bootID != lastBootID
    }
    return false
}

/// How long to wait before reconnecting: 1, 2, 4, then 8 seconds.
public func reconnectDelay(attempt: Int) -> TimeInterval {
    let doublings = min(max(attempt, 0), 3)
    return TimeInterval(1 << doublings)
}
