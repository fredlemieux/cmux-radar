// MUTATION-VERIFIED: killed 33/33 mutants on 2026-12-04 (SuggestedReplies.swift); Muter killed 28, the 5 it reported as survived fail these tests when applied by hand
@testable import RadarCore
import Testing

extension SuggestedRepliesTests {
    /// The list need not be the very last thing: up to `maxClosingLines` lines of prose may close
    /// the reply under it, as long as one asks a question (docs/SPEC.md §4).
    struct WithClosingLinesUnderTheList {
        @Test func `offers the list under a closing question`() {
            #expect(suggestedReplies(from: optionsWithClosingLine).map(\.label) == ["Behind a feature flag", "For everyone at once"])
        }

        @Test func `offers the list under a remark and a question`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n\nHappy either way.\nWhich one?").count == 2)
        }

        @Test func `offers the list under a question in bold`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n\n**Which one?**").count == 2)
        }

        @Test func `offers nothing under a closing line that asks nothing`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n\nTests pass.").isEmpty)
        }

        @Test func `offers nothing under three closing lines`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n\nOne.\nTwo.\nWhich?").isEmpty)
        }

        @Test func `does not count blank lines`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n\n\nOne.\n\n\nWhich?\n\n").count == 2)
        }

        @Test func `does not count decoration lines`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n\n━━━ Next ━━━\nOne.\n---\nWhich?").count == 2)
        }

        @Test func `counts a heading as a closing line`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n## Next\nOne.\nWhich?").isEmpty)
        }

        @Test func `offers nothing when only prose is left`() {
            #expect(suggestedReplies(from: "\n\nOne.\nWhich?").isEmpty)
        }

        @Test func `keeps an indented line under the last item as detail`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n   until Monday\nWhich one?").map(\.label) == ["Ship", "Wait"])
        }

        /// Deliberately offered: a question under a list can't be told apart from a menu without
        /// reading the words, and the rule stays language-agnostic. The chips still need a click.
        @Test func `offers a list of completed steps under a yes or no question`() {
            #expect(suggestedReplies(from: stepsThenYesNoQuestion).count == 2)
        }
    }

    struct WithCode {
        @Test func `offers nothing for a list inside a code block`() {
            #expect(suggestedReplies(from: listInsideCodeBlock).isEmpty)
        }

        @Test func `offers nothing for a list followed by a code block`() {
            #expect(suggestedReplies(from: "1. Ship\n2. Wait\n```\nmake\n```").isEmpty)
        }

        @Test func `offers nothing for a list in an unclosed code block`() {
            #expect(suggestedReplies(from: "```\n1. Ship\n2. Wait").isEmpty)
        }

        @Test func `offers a list after a closed code block`() {
            #expect(suggestedReplies(from: "```\nx\n```\n1. Ship\n2. Wait").count == 2)
        }
    }
}

struct SuggestionsTests {
    @Test func `marks a list under a closing question`() {
        #expect(suggestions(from: optionsWithClosingLine).underClosingQuestion)
    }

    @Test func `doesn't mark a list that ends the message`() {
        #expect(!suggestions(from: "Pick:\n1. Ship\n2. Wait").underClosingQuestion)
    }

    @Test func `doesn't mark a list with only decoration under it`() {
        #expect(!suggestions(from: "1. Ship\n2. Wait\n\n---").underClosingQuestion)
    }

    @Test func `doesn't mark a message without chips`() {
        #expect(!suggestions(from: "1. Ship\n\nWhich?").underClosingQuestion)
    }

    @Test func `a blank line isn't prose`() {
        #expect(!isProse("  "))
    }

    @Test func `a decoration line isn't prose`() {
        #expect(!isProse("━━━ Next ━━━"))
    }

    @Test func `finds prose among blank lines`() {
        #expect(containsProse(["", "Which?", ""]))
    }

    @Test func `finds no prose among blank and decoration lines`() {
        #expect(!containsProse(["", "---"]))
    }
}

struct ClosingLinesTests {
    @Test func `keeps the lines from the list upwards under a question`() {
        #expect(withoutClosingLines(["Which?", "", "2. B", "1. A"]) == ["2. B", "1. A"])
    }

    @Test func `keeps a list that ends the message`() {
        #expect(withoutClosingLines(["2. B", "1. A"]) == ["2. B", "1. A"])
    }

    @Test func `starts at an indented line`() {
        #expect(withoutClosingLines(["   detail", "1. A"]) == ["   detail", "1. A"])
    }

    @Test func `is nil past the closing line limit`() {
        #expect(withoutClosingLines(["c?", "b", "a", "1. A"]) == nil)
    }

    @Test func `is nil under prose that asks nothing`() {
        #expect(withoutClosingLines(["b", "a", "1. A"]) == nil)
    }

    @Test func `is nil at code`() {
        #expect(withoutClosingLines([codeLine, "1. A"]) == nil)
    }

    @Test func `is empty without a list`() {
        #expect(withoutClosingLines(["a", ""]) == [])
    }

    @Test func `a question ends in a question mark`() {
        #expect(isQuestion("Which one?  "))
    }

    @Test func `a statement is not a question`() {
        #expect(!isQuestion("Done."))
    }
}

struct CodeFlagsTests {
    @Test func `marks fences and the lines inside them`() {
        #expect(codeFlags(["a", "```", "b", "```", "c"]) == [false, true, true, true, false])
    }
}
