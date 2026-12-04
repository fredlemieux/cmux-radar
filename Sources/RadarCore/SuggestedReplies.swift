/// A reply chip offered from the agent's own numbered list; choosing it sends `number`.
public struct SuggestedReply: Equatable, Sendable {
    public let number: Int
    public let label: String

    public init(number: Int, label: String) {
        self.number = number
        self.label = label
    }
}

/// Lines of prose a reply may close with under its list and still offer the list as chips: a
/// closing question, or a remark and a question. More means the reply moved on (docs/SPEC.md §4).
let maxClosingLines = 2

/// Stands in for a code line (a fence or a line inside one): never part of a list or its close.
let codeLine = "\u{1}code"

/// The numbered list in the final section of the agent's message, as reply chips (docs/SPEC.md §4).
///
/// Chips type a number and Enter into a terminal, so the rule is strict. The list either ends the
/// message, or has at most `maxClosingLines` lines of prose under it, one of which asks a question
/// (ends in `?`). Blank and decoration lines don't count; code (a fence or a line inside one)
/// anywhere from the list down rules chips out. The list is numbered `1.` (or `1)`) upwards
/// without gaps, with at least two items. Items may carry indented detail lines, nested bullets or
/// numbered sublists, and blank lines may sit between them. Anything else gives no suggestions:
/// Radar never makes replies up.
public func suggestedReplies(from message: String?) -> [SuggestedReply] {
    suggestions(from: message).replies
}

/// The chips `suggestedReplies` offers, and whether they come from a list under a closing
/// question rather than a list that ends the message.
public struct Suggestions: Equatable, Sendable {
    public let replies: [SuggestedReply]
    /// Inferred from a question under the list: the list may be a report, not a menu, so these
    /// chips need a click (where the label is seen), never a keyboard shortcut.
    public let underClosingQuestion: Bool
}

/// `suggestedReplies`, with where the chips came from.
public func suggestions(from message: String?) -> Suggestions {
    let none = Suggestions(replies: [], underClosingQuestion: false)
    guard let message else {
        return none
    }
    let lines = message.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    let flags = codeFlags(lines)
    var bottomUp: [String] = []
    for index in lines.indices.reversed() {
        bottomUp.append(flags[index] ? codeLine : lines[index])
    }
    guard let list = withoutClosingLines(bottomUp) else {
        return none
    }
    let items = closingList(list)
    guard isOrderedFromOne(items), items.count >= 2 else {
        return none
    }
    return Suggestions(replies: items, underClosingQuestion: containsProse(bottomUp.prefix(bottomUp.count - list.count)))
}

/// Reading up from the last line, drops the closing lines under the list: the lines from the
/// first list item or indented line upwards. Nil when the close rules chips out: code, more than
/// `maxClosingLines` lines of prose, or prose that asks nothing.
func withoutClosingLines(_ bottomUp: [String]) -> [String]? {
    var prose = 0
    var asks = false
    for (index, line) in bottomUp.enumerated() {
        if line == codeLine {
            return nil
        }
        if listItem(line) != nil || (!isBlank(line) && indentation(line) > 0) {
            return prose == 0 || asks ? Array(bottomUp[index...]) : nil
        }
        if isProse(line) {
            prose += 1
            asks = asks || isQuestion(line)
        }
        if prose > maxClosingLines {
            return nil
        }
    }
    return []
}

/// A line that counts as prose under a list: not blank, not decoration.
func isProse(_ line: String) -> Bool {
    !isBlank(line) && !isDecoration(withoutTrailingWhitespace(plainMarkdown(line)))
}

/// Whether any of `lines` is prose.
func containsProse(_ lines: ArraySlice<String>) -> Bool {
    for line in lines where isProse(line) {
        return true
    }
    return false
}

/// A line that asks something: it ends in `?` once markdown syntax is gone.
func isQuestion(_ line: String) -> Bool {
    trimmed(Substring(plainMarkdown(line))).hasSuffix("?")
}

/// Walks up from the last line, collecting the top-level items of the closing list.
///
/// The list runs up to the first unindented line that isn't an item. Its top level is the
/// shallowest item indent in it, so deeper lines (detail, nested bullets, a numbered sublist, even
/// one under the last item) are skipped. It stops at item 1 or at an item out of sequence (an
/// earlier list above a blank line).
func closingList(_ bottomUp: [String]) -> [SuggestedReply] {
    let region = Array(bottomUp.prefix(while: isInListRegion))
    let level = listLevel(region)
    var items: [SuggestedReply] = []
    for line in region where isAtLevel(line, level) {
        guard let item = listItem(line), continuesUpwards(item, before: items.first) else {
            break
        }
        items.insert(item, at: 0)
        if item.number == 1 {
            break
        }
    }
    return items
}

/// A list item, a blank line, or an indented line: anything that can sit inside a closing list.
func isInListRegion(_ line: String) -> Bool {
    isBlank(line) || indentation(line) > 0 || listItem(line) != nil
}

/// The shallowest indent of an item in the region: the list's top level.
func listLevel(_ region: [String]) -> Int? {
    region.compactMap(itemIndentation).min()
}

/// A line's indent if it's a list item.
func itemIndentation(_ line: String) -> Int? {
    listItem(line).map { _ in indentation(line) }
}

/// A non-blank line at the list's top level.
func isAtLevel(_ line: String, _ level: Int?) -> Bool {
    !isBlank(line) && indentation(line) == level
}

/// Reading upwards, each item is numbered one less than the item below it.
func continuesUpwards(_ item: SuggestedReply, before below: SuggestedReply?) -> Bool {
    guard let below else {
        return true
    }
    return item.number == below.number - 1
}

/// Leading whitespace characters.
func indentation(_ line: String) -> Int {
    line.prefix(while: \.isWhitespace).count
}

func isBlank(_ line: String) -> Bool {
    line.allSatisfy(\.isWhitespace)
}

/// `"2. Everyone"`, `"2) Everyone"` or `"**2.** Everyone"` → `SuggestedReply(number: 2, label: "Everyone")`.
/// A space must follow the marker, so `1.5 GB` is not an item. Markdown emphasis is dropped.
func listItem(_ line: String) -> SuggestedReply? {
    let start = withoutEmphasisMarker(line.drop(while: \.isWhitespace))
    let digits = start.prefix(while: isASCIIDigit)
    let afterDigits = start.dropFirst(digits.count)
    guard let number = Int(digits), let marker = afterDigits.first, isListMarker(marker) else {
        return nil
    }
    let rest = withoutEmphasisMarker(afterDigits.dropFirst())
    guard rest.first?.isWhitespace ?? false else {
        return nil
    }
    let label = plainText(rest)
    return label.isEmpty ? nil : SuggestedReply(number: number, label: label)
}

func isListMarker(_ character: Character) -> Bool {
    character == "." || character == ")"
}

/// `0`–`9` only: other scripts' digits are not list numbers.
func isASCIIDigit(_ character: Character) -> Bool {
    character.isASCII && character.isNumber
}

/// Drops a leading `**` or `__` (bold around the number).
func withoutEmphasisMarker(_ text: Substring) -> Substring {
    text.hasPrefix("**") || text.hasPrefix("__") ? text.dropFirst(2) : text
}

/// The label, trimmed, without emphasis or code ticks that wrap the whole of it. Markers inside
/// it (`__init__`) are kept.
func plainText(_ text: Substring) -> String {
    var label = trimmed(text)
    for marker in ["**", "__", "`"] where isWrapped(label, in: marker) {
        label = trimmed(label.dropFirst(marker.count).dropLast(marker.count))
    }
    return String(label)
}

/// `**Ship**` is wrapped in `**`; `**` alone is not.
func isWrapped(_ text: Substring, in marker: String) -> Bool {
    text.count > marker.count * 2 && text.hasPrefix(marker) && text.hasSuffix(marker)
}

func trimmed(_ text: Substring) -> Substring {
    let start = text.drop(while: \.isWhitespace)
    return start.dropLast(start.reversed().prefix(while: \.isWhitespace).count)
}

/// Numbered 1, 2, 3… in order.
func isOrderedFromOne(_ items: [SuggestedReply]) -> Bool {
    items.enumerated().allSatisfy { $0.element.number == $0.offset + 1 }
}
