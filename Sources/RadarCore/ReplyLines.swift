// A reply as lines: prose with decoration and markdown syntax dropped, and code kept as written.

/// One line of a reply. Prose is plain text (blank for decoration, fences and headings' edges);
/// code is the fenced line as written.
struct ReplyLine: Equatable {
    let text: String
    let isCode: Bool
    var isHeading = false
}

/// Label words a decoration line may carry beside its rule: a rule beside a short label, such as
/// `=== Step 2 of 5 ===` (four words), is layout; five or more words is a sentence.
let maxDecorationLabelWords = 4

/// The reply's lines. Fence lines become blank prose (a paragraph break), lines inside a fence
/// are code, decoration becomes blank, headings stand apart as their own paragraph, and markdown
/// syntax is dropped from prose. Trailing whitespace goes.
func readableLines(_ message: String) -> [ReplyLine] {
    var lines: [ReplyLine] = []
    var inFence = false
    for raw in message.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
        let line = String(raw)
        if isFence(line) {
            inFence.toggle()
            lines.append(ReplyLine(text: "", isCode: false))
        } else if inFence {
            lines.append(ReplyLine(text: withoutTrailingWhitespace(line), isCode: true))
        } else {
            lines += proseLines(line)
        }
    }
    return lines
}

/// A prose line as plain text: blank when it is decoration, set apart when it is a heading.
func proseLines(_ line: String) -> [ReplyLine] {
    let heading = headingText(line)
    let text = withoutTrailingWhitespace(plainMarkdown(heading ?? line))
    let blank = ReplyLine(text: "", isCode: false)
    if isDecoration(text) {
        return [blank]
    }
    let prose = ReplyLine(text: text, isCode: false, isHeading: heading != nil)
    return heading == nil ? [prose] : [blank, prose, blank]
}

/// Whether each line is a fence or inside one: code, not prose.
func codeFlags(_ lines: [String]) -> [Bool] {
    var flags: [Bool] = []
    var inFence = false
    for line in lines {
        let fence = isFence(line)
        flags.append(fence || inFence)
        if fence {
            inFence.toggle()
        }
    }
    return flags
}

/// A rule (`━━━━`, `---`, `* * *`), or a rule beside a short label (`━━━ Results ━━━`):
/// layout, not content.
func isDecoration(_ line: String) -> Bool {
    let words = line.split(whereSeparator: \.isWhitespace)
    guard let first = words.first, let last = words.last else {
        return false
    }
    if isSpacedRule(line) {
        return true
    }
    guard isRule(first) || isRule(last) else {
        return false
    }
    var labelWords = 0
    for word in words where !isRule(word) {
        labelWords += 1
    }
    return labelWords <= maxDecorationLabelWords
}

/// Three or more rule characters and nothing else but spaces: `* * *`.
func isSpacedRule(_ line: String) -> Bool {
    var marks = 0
    for character in line where !character.isWhitespace {
        guard isRuleCharacter(character) else {
            return false
        }
        marks += 1
    }
    return marks >= 3
}

/// A word made of three or more rule characters: `━━━`, `---`.
func isRule(_ word: Substring) -> Bool {
    word.count >= 3 && word.allSatisfy(isRuleCharacter)
}

/// Box drawing (U+2500–U+257F), dashes (em, en, hyphen) and `= _ * ~`.
func isRuleCharacter(_ character: Character) -> Bool {
    if "\u{2014}\u{2013}-=_*~".contains(character) {
        return true
    }
    guard let scalar = character.unicodeScalars.first else {
        return false
    }
    return scalar.value >= 0x2500 && scalar.value <= 0x257F
}

/// A code fence: ```` ``` ```` or `~~~`, after any indent.
func isFence(_ line: String) -> Bool {
    let start = line.drop(while: \.isWhitespace)
    return start.hasPrefix("```") || start.hasPrefix("~~~")
}

/// The text of an ATX heading (`## Result` → `Result`), or nil when the line isn't one.
func headingText(_ line: String) -> String? {
    let start = line.drop(while: \.isWhitespace)
    let hashes = runLength(of: "#", in: Array(start), from: 0)
    let rest = start.dropFirst(hashes)
    guard hashes >= 1, hashes <= 6, rest.first?.isWhitespace ?? false else {
        return nil
    }
    return String(trimmed(rest))
}

func withoutTrailingWhitespace(_ text: String) -> String {
    String(text.dropLast(text.reversed().prefix(while: \.isWhitespace).count))
}
