// Markdown syntax dropped from prose, only where it is unambiguous, in one pass per line.

/// The line without markdown syntax: links reduced to their text, paired emphasis markers
/// dropped, and code ticks dropped with the code inside them kept as written. Strikethrough
/// (`~~old~~`) is kept, so struck-out text never reads as live.
func plainMarkdown(_ line: String) -> String {
    var plain = ""
    var inCode = false
    for segment in withoutLinkSyntax(line).split(separator: "`", omittingEmptySubsequences: false) {
        plain += inCode ? String(segment) : withoutEmphasis(segment)
        inCode.toggle()
    }
    return plain
}

/// `[text](url)` → `text`, `![alt](url)` → `alt`. Brackets that aren't a link stay. Linear: the
/// next `)` from every position is found once, up front.
func withoutLinkSyntax(_ line: String) -> String {
    let characters = Array(line)
    let closers = nextCloseParen(characters)
    var plain: [Character] = []
    var open = Int?.none
    var index = 0
    while index < characters.count {
        let character = characters[index]
        let target = index + 1 < characters.count && characters[index + 1] == "(" ? closers[index + 1] : nil
        if character == "]", let start = open, let end = target {
            let text = plain[(start + 1)...]
            plain.removeSubrange(start...)
            if plain.last == "!" {
                plain.removeLast()
            }
            plain += text
            open = nil
            index = end + 1
        } else {
            if character == "[" {
                open = plain.count
            } else if character == "]" {
                open = nil
            }
            plain.append(character)
            index += 1
        }
    }
    return String(plain)
}

/// For each position, the index of the first `)` at or after it.
func nextCloseParen(_ characters: [Character]) -> [Int?] {
    var closers = [Int?](repeating: nil, count: characters.count)
    var next = Int?.none
    var index = characters.count - 1
    while index >= 0 {
        next = characters[index] == ")" ? index : next
        closers[index] = next
        index -= 1
    }
    return closers
}

/// A run of one or two `*` or `_` that may open or close emphasis.
struct DelimiterRun {
    let start: Int
    let length: Int
    let character: Character
    let canOpen: Bool
    let canClose: Bool
}

/// Drops `*`/`_` runs (one or two long) that pair up around text: `**bold**`, `*odd*`, `_quiet_`.
/// A run that doesn't pair stays, so `__init__.py`, `src/**/*.ts`, `snake_case` and `2 * 3` are
/// left as written.
func withoutEmphasis(_ text: Substring) -> String {
    let characters = Array(text)
    var dropped = [Bool](repeating: false, count: characters.count)
    var openers: [DelimiterRun] = []
    for run in delimiterRuns(characters) {
        if run.canClose, let opener = openers.last, opener.character == run.character, opener.length == run.length {
            openers.removeLast()
            markDropped(opener, in: &dropped)
            markDropped(run, in: &dropped)
        } else if run.canOpen {
            openers.append(run)
        }
    }
    var plain = ""
    for (index, character) in characters.enumerated() where !dropped[index] {
        plain.append(character)
    }
    return plain
}

func markDropped(_ run: DelimiterRun, in dropped: inout [Bool]) {
    for index in run.start ..< run.start + run.length {
        dropped[index] = true
    }
}

/// Every run of `*` or `_` up to two long, with whether it can open or close emphasis. Each
/// character is visited once.
func delimiterRuns(_ characters: [Character]) -> [DelimiterRun] {
    var runs: [DelimiterRun] = []
    var index = 0
    while index < characters.count {
        let character = characters[index]
        let length = runLength(of: character, in: characters, from: index)
        if isEmphasisMarker(character), length <= 2 {
            runs.append(DelimiterRun(
                start: index,
                length: length,
                character: character,
                canOpen: opensEmphasis(characters, before: index, after: index + length),
                canClose: closesEmphasis(characters, before: index, after: index + length),
            ))
        }
        // At least one: always moves on, whatever `runLength` returns.
        index += max(length, 1)
    }
    return runs
}

func isEmphasisMarker(_ character: Character) -> Bool {
    character == "*" || character == "_"
}

/// Opens when the line edge, a space or `(` is before it and text follows it.
func opensEmphasis(_ characters: [Character], before start: Int, after end: Int) -> Bool {
    let outside = start > 0 ? characters[start - 1] : nil
    let inside = end < characters.count ? characters[end] : nil
    return (isEdge(outside) || outside == "(") && !isEdge(inside)
}

/// Closes when text is before it and the line edge or a space follows it, possibly after one
/// closing punctuation mark (`**bold**.`). `__init__.py` doesn't close: a letter follows the `.`.
func closesEmphasis(_ characters: [Character], before start: Int, after end: Int) -> Bool {
    let inside = start > 0 ? characters[start - 1] : nil
    let outside = end < characters.count ? characters[end] : nil
    let beyond = end + 1 < characters.count ? characters[end + 1] : nil
    return !isEdge(inside) && (isEdge(outside) || (isClosingPunctuation(outside) && isEdge(beyond)))
}

/// The line edge or whitespace.
func isEdge(_ character: Character?) -> Bool {
    guard let character else {
        return true
    }
    return character.isWhitespace
}

func isClosingPunctuation(_ character: Character?) -> Bool {
    guard let character else {
        return false
    }
    return ".,;:!?)".contains(character)
}

/// How many times `character` repeats from `start`.
func runLength(of character: Character, in characters: [Character], from start: Int) -> Int {
    var end = start
    while end < characters.count, characters[end] == character {
        end += 1
    }
    return end - start
}
