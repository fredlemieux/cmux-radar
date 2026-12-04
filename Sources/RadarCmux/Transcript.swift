internal import Foundation

/// The last prompt and the last reply in a Claude Code transcript: the text the event stream
/// redacts (docs/SPEC.md §2, "text resolver").
public struct TranscriptText: Equatable, Sendable {
    public let lastUserMessage: String?
    public let lastAgentMessage: String?

    public init(lastUserMessage: String?, lastAgentMessage: String?) {
        self.lastUserMessage = lastUserMessage
        self.lastAgentMessage = lastAgentMessage
    }
}

/// How much of a transcript's end to read first. Transcripts grow to many megabytes, and the
/// last reply is nearly always in this tail.
public let transcriptTailBytes = 256 * 1024

/// The most of a transcript's end Radar reads, when the first tail held no reply or no prompt.
/// cmux reads the same 1 MB when it summarises a turn (`readTranscriptSummary`, CLI/cmux.swift).
public let transcriptMaxTailBytes = 1024 * 1024

/// One transcript line. Claude Code writes one JSON object per line; only messages count.
struct WireTranscriptEntry: Decodable {
    let type: String?
    /// Claude Code's own notes in the user's name (caveats, command output).
    let isMeta: Bool
    /// A subagent's message, not the session's own.
    let isSidechain: Bool
    /// A compaction summary (`isCompactSummary`) or another line Claude Code shows only in its
    /// transcript view (`isVisibleInTranscriptOnly`). Written as a user line, but not a prompt.
    let isSummary: Bool
    let message: WireTranscriptMessage?

    enum CodingKeys: String, CodingKey {
        case type, isMeta, isSidechain, message, isCompactSummary, isVisibleInTranscriptOnly
    }

    /// A missing flag is false.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        isMeta = try container.decodeIfPresent(Bool.self, forKey: .isMeta) ?? false
        isSidechain = try container.decodeIfPresent(Bool.self, forKey: .isSidechain) ?? false
        let compacted = try container.decodeIfPresent(Bool.self, forKey: .isCompactSummary) ?? false
        let transcriptOnly = try container.decodeIfPresent(Bool.self, forKey: .isVisibleInTranscriptOnly) ?? false
        isSummary = compacted || transcriptOnly
        message = try container.decodeIfPresent(WireTranscriptMessage.self, forKey: .message)
    }
}

struct WireTranscriptMessage: Decodable {
    /// The API message id. Claude Code writes each content block of a reply on its own line, all
    /// with the reply's id.
    let id: String?
    let content: WireTranscriptContent?
}

/// A message's `content`: a plain string, or a list of typed blocks.
struct WireTranscriptContent: Decodable {
    let blocks: [WireContentBlock]

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            blocks = [WireContentBlock(type: "text", text: text)]
        } else {
            blocks = try container.decode([WireContentBlock].self)
        }
    }
}

/// `text`, `tool_use`, `tool_result`, `thinking`, `image`…
struct WireContentBlock: Decodable {
    let type: String?
    let text: String?
}

/// The last prompt and reply in the end of a transcript. The tail's first line is usually cut
/// through; it isn't valid JSON, so it is skipped like any other unreadable line.
///
/// The reply is the text of the last assistant message that has any, its blocks joined: tool
/// calls and thinking are skipped. The prompt is the last thing the user typed, not tool results,
/// Claude Code's meta notes, command wrappers or the "interrupted" marker.
public func transcriptText(_ tail: String) -> TranscriptText {
    var reply: String?
    var replyID: String?
    var prompt: String?
    // Only `\n` ends a line: Claude Code writes U+2028 and U+2029 raw inside JSON strings.
    for line in tail.split(separator: "\n") {
        guard let entry = decodeLine(WireTranscriptEntry.self, from: String(line)), isOwnMessage(entry) else {
            continue
        }
        let blocks = entry.message?.content?.blocks ?? []
        if entry.type == "assistant", let text = joinedText(blocks) {
            let id = entry.message?.id
            reply = adding(text, to: reply, sameMessage: continuesReply(id, replyID))
            replyID = id
        } else if entry.type == "user", !entry.isSummary, let text = promptText(blocks) {
            prompt = text
        }
    }
    return TranscriptText(lastUserMessage: prompt, lastAgentMessage: reply)
}

/// The session's own messages: not Claude Code's meta notes, not a subagent's.
func isOwnMessage(_ entry: WireTranscriptEntry) -> Bool {
    !entry.isMeta && !entry.isSidechain
}

/// Another line of the same reply: it carries the reply's message id.
func continuesReply(_ id: String?, _ replyID: String?) -> Bool {
    id != nil && id == replyID
}

/// The reply with `text` added: another line of the same message extends it, any other replaces it.
func adding(_ text: String, to reply: String?, sameMessage: Bool) -> String {
    sameMessage ? (reply ?? "") + "\n\n" + text : text
}

/// The text blocks, trimmed and joined; nil when there are none.
func joinedText(_ blocks: [WireContentBlock]) -> String? {
    var parts: [String] = []
    for block in blocks where block.type == "text" {
        let text = (block.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            parts.append(text)
        }
    }
    return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
}

/// What the user typed. A tool result comes back as a user message, and Claude Code wraps slash
/// commands, their output and system notes in `<tags>`: none of those is a prompt.
func promptText(_ blocks: [WireContentBlock]) -> String? {
    for block in blocks where block.type == "tool_result" {
        return nil
    }
    guard let text = joinedText(blocks), !text.hasPrefix("<"), !text.hasPrefix("[Request interrupted") else {
        return nil
    }
    return text
}

/// The first tail read missed the reply or the prompt, so a wider one may find it.
public func needsWiderRead(_ text: TranscriptText) -> Bool {
    text.lastAgentMessage == nil || text.lastUserMessage == nil
}
