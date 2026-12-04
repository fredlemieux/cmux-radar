// What a card shows of the agent's last reply (docs/SPEC.md §4, Card summaries).
//
// Agents put the ask, the options and the result at the end of a reply, after preamble and,
// often, decoration (rules, section markers). The summary is the question near the end if there
// is one, else the last paragraph, once decoration and markdown syntax are gone. A user-provided
// summary line wins over both when one matches.

/// The user's own summary marker: a regular expression (plain text such as `TL;DR:` matches
/// itself), matched one line at a time from the end of the reply. The last matching line, with
/// the match removed, is the summary.
///
/// Holds the pattern, checked on creation, and compiles it once per reply (`Regex` isn't
/// `Sendable`, so a compiled one couldn't cross actors).
public struct SummaryLine: Sendable {
    let pattern: String

    /// Throws when `pattern` isn't a valid regular expression.
    public init(pattern: String) throws {
        _ = try Regex(pattern)
        self.pattern = pattern
    }
}

/// Everything a card derives from one reply, computed once per reply (not per render).
public struct ReplyDigest: Equatable, Sendable {
    public let summary: String?
    /// The whole reply, readable, for an expanded card. Empty when it would only repeat the summary.
    public let detail: [ReplyBlock]
    public let replies: [SuggestedReply]
    /// The chips come from a list under a closing question (`Suggestions.underClosingQuestion`):
    /// clickable, but not for keyboard shortcuts.
    public let repliesUnderQuestion: Bool
}

/// A paragraph run of prose, or a block of code shown as written.
public struct ReplyBlock: Equatable, Sendable {
    public let text: String
    public let isCode: Bool

    public init(text: String, isCode: Bool) {
        self.text = text
        self.isCode = isCode
    }
}

/// Paragraphs from the end of the reply searched for a question to show as the summary.
let questionParagraphs = 3
/// The summary line is only looked for in this many bytes from the end of the reply...
let summaryLineWindow = 4096
/// ...and only on lines up to this long, so a slow pattern meets bounded input.
let summaryLineMaxLength = 512

/// The summary, the expanded detail and the chips of `message`, in one pass over its lines.
public func replyDigest(of message: String, summaryLine: SummaryLine? = nil) -> ReplyDigest {
    let lines = readableLines(message)
    let summary = cardSummary(lines, summaryLine: summaryLine)
    let blocks = readableBlocks(lines)
    let repeatsSummary = blocks == [ReplyBlock(text: summary ?? "", isCode: false)]
    let chips = suggestions(from: message)
    return ReplyDigest(
        summary: summary,
        detail: repeatsSummary ? [] : blocks,
        replies: chips.replies,
        repliesUnderQuestion: chips.underClosingQuestion,
    )
}

/// The card's summary of `message`. Nil when nothing readable is left.
public func cardSummary(of message: String?, summaryLine: SummaryLine? = nil) -> String? {
    guard let message else {
        return nil
    }
    return cardSummary(readableLines(message), summaryLine: summaryLine)
}

/// The summary line if one matches, else the question near the end, else the last paragraph.
func cardSummary(_ lines: [ReplyLine], summaryLine: SummaryLine?) -> String? {
    if let summaryLine, let picked = lastMatch(of: summaryLine, in: lines) {
        return picked
    }
    return lastQuestion(lines) ?? lastParagraph(lines)
}

/// The whole reply as `readableBlocks`, joined: prose and code in order.
func readableText(of message: String?) -> String? {
    guard let message else {
        return nil
    }
    let blocks = readableBlocks(readableLines(message))
    var texts: [String] = []
    for block in blocks {
        texts.append(block.text)
    }
    return texts.isEmpty ? nil : texts.joined(separator: "\n\n")
}

/// Prose lines grouped into blocks (blank runs collapsed to one blank line), and code lines into
/// code blocks kept as written.
func readableBlocks(_ lines: [ReplyLine]) -> [ReplyBlock] {
    var blocks: [ReplyBlock] = []
    var current: [String] = []
    var currentIsCode = false
    for line in lines {
        if line.isCode != currentIsCode {
            appendBlock(current, isCode: currentIsCode, to: &blocks)
            current = []
            currentIsCode = line.isCode
        }
        let skipsBlank = !line.isCode && isBlank(line.text) && (current.last.map(isBlank) ?? true)
        if !skipsBlank {
            current.append(line.text)
        }
    }
    appendBlock(current, isCode: currentIsCode, to: &blocks)
    return blocks
}

/// Adds `lines` as a block, without a trailing blank prose line; nothing when empty.
func appendBlock(_ lines: [String], isCode: Bool, to blocks: inout [ReplyBlock]) {
    var kept = lines
    if !isCode, kept.last.map(isBlank) ?? false {
        kept.removeLast()
    }
    if !kept.isEmpty {
        blocks.append(ReplyBlock(text: kept.joined(separator: "\n"), isCode: isCode))
    }
}

/// The last line ending in `?` within the last `questionParagraphs` paragraphs, trimmed. Code
/// and headings never count: a heading such as "Why did the build fail?" titles an answer.
func lastQuestion(_ lines: [ReplyLine]) -> String? {
    var paragraphs = 0
    var inParagraph = false
    for line in lines.reversed() {
        let text = line.isCode ? "" : line.text
        if isBlank(text) {
            paragraphs += inParagraph ? 1 : 0
            inParagraph = false
        } else if paragraphs < questionParagraphs {
            inParagraph = true
            let candidate = trimmed(Substring(text))
            if candidate.hasSuffix("?"), !line.isHeading {
                return String(candidate)
            }
        }
    }
    return nil
}

/// The last block of non-blank prose lines, each trimmed.
func lastParagraph(_ lines: [ReplyLine]) -> String? {
    var paragraph: [String] = []
    for line in lines.reversed() {
        let text = line.isCode ? "" : line.text
        if !isBlank(text) {
            paragraph.insert(String(trimmed(Substring(text))), at: 0)
        } else if !paragraph.isEmpty {
            break
        }
    }
    return paragraph.isEmpty ? nil : paragraph.joined(separator: "\n")
}

/// The last prose line `rule` matches, with the match removed and trimmed, looking only at the
/// last `summaryLineWindow` bytes and skipping lines over `summaryLineMaxLength`. Lines left
/// empty are skipped.
func lastMatch(of rule: SummaryLine, in lines: [ReplyLine]) -> String? {
    guard let regex = try? Regex(rule.pattern) else {
        return nil
    }
    var budget = summaryLineWindow
    for line in lines.reversed() {
        budget -= line.text.utf8.count + 1
        if budget < 0 {
            return nil
        }
        if let rest = matchRemainder(of: regex, in: line) {
            return rest
        }
    }
    return nil
}

/// What's left of a prose line after `regex`'s match, trimmed; nil when it doesn't match, is too
/// long, is code, or nothing is left.
func matchRemainder(of regex: Regex<AnyRegexOutput>, in line: ReplyLine) -> String? {
    guard !line.isCode, line.text.utf8.count <= summaryLineMaxLength, let match = line.text.firstMatch(of: regex) else {
        return nil
    }
    let text = line.text
    let rest = trimmed(Substring(text[..<match.range.lowerBound] + text[match.range.upperBound...]))
    return rest.isEmpty ? nil : String(rest)
}
