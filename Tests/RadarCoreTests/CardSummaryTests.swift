// MUTATION-VERIFIED: killed 15/15 mutants on 2026-12-04 (CardSummary.swift); Muter killed 10, the 5 it reported as survived fail these tests when applied by hand
import PropertyBased
@testable import RadarCore
import Testing

struct CardSummaryTests {
    @Test func `has no summary without a message`() {
        #expect(cardSummary(of: nil) == nil)
    }

    @Test func `has no summary for a message of decoration only`() {
        #expect(cardSummary(of: "━━━ Results ━━━\n\n---") == nil)
    }

    @Test func `is the whole message when it is one line`() {
        #expect(cardSummary(of: "All done.") == "All done.")
    }

    struct WithAPreambleHeavyReply {
        @Test func `is the ask at the end`() {
            #expect(cardSummary(of: preambleHeavyReply) == "Tests pass locally. Want me to open the pull request?")
        }
    }

    struct WithADecorationHeavyReply {
        @Test func `skips the closing rule and section markers`() {
            #expect(
                cardSummary(of: decorationHeavyReply)
                    == "Result: the stale entries came from a missing ttl on the warm path. Fixed and covered by a test.",
            )
        }
    }

    struct WithAQuestion {
        @Test func `is the closing question under options`() {
            #expect(cardSummary(of: optionsWithClosingLine) == "Which do you prefer?")
        }

        @Test func `is the question above a sign-off`() {
            #expect(cardSummary(of: questionThenSignOff) == "Want me to open the pull request?")
        }

        @Test func `is the question above the options it frames`() {
            #expect(cardSummary(of: questionAboveOptions) == "Which storage should the cache use?")
        }

        @Test func `is the question line, not its whole paragraph`() {
            #expect(cardSummary(of: "Done.\nShip it?\n- or not") == "Ship it?")
        }

        @Test func `finds a question two paragraphs up`() {
            #expect(cardSummary(of: "Why?\n\nOne.\n\nTwo.") == "Why?")
        }

        @Test func `ignores a question three paragraphs up`() {
            #expect(cardSummary(of: "Why?\n\nOne.\n\nTwo.\n\nThree.") == "Three.")
        }

        @Test func `ignores a question in a heading`() {
            let reply = "## Why did the build fail?\n\nThe cache key ignored the lockfile.\n\nFixed and covered by a test."
            #expect(cardSummary(of: reply) == "Fixed and covered by a test.")
        }

        @Test func `ignores a question in code`() {
            #expect(cardSummary(of: "Done.\n```\nok?\n```") == "Done.")
        }
    }

    struct WithAParagraphOfSeveralLines {
        @Test func `keeps every line of the paragraph`() {
            #expect(cardSummary(of: "Intro.\n\nFirst line\nsecond line") == "First line\nsecond line")
        }

        @Test func `trims each line`() {
            #expect(cardSummary(of: "  - one  \n  - two") == "- one\n- two")
        }
    }

    struct WithACodeBlockAtTheEnd {
        @Test func `is the paragraph above the code`() {
            #expect(cardSummary(of: "Ran:\n```sh\nmake test\n```") == "Ran:")
        }

        @Test func `is the paragraph below the code`() {
            #expect(cardSummary(of: "```\nx\n```\nRan it.") == "Ran it.")
        }

        @Test func `ends the paragraph above an empty code block`() {
            #expect(cardSummary(of: "Before.\n```\n```\nAfter.") == "After.")
        }

        @Test func `has no summary when the code block never closes`() {
            #expect(cardSummary(of: "```\nlet x = 1") == nil)
        }
    }

    struct WithARuleBetweenLines {
        @Test func `ends the paragraph at the rule`() {
            #expect(cardSummary(of: "Line one\n---\nLine two") == "Line two")
        }
    }

    struct WithAHeadingAboveTheLastParagraph {
        @Test func `is the paragraph under the heading`() {
            #expect(cardSummary(of: "## Result\nShipped.") == "Shipped.")
        }

        @Test func `is the heading text when the heading is last`() {
            #expect(cardSummary(of: "Did a thing.\n\n## Done") == "Done")
        }
    }

    @Test func `never contains a decoration line`() async {
        await propertyCheck(input: replyLine.array(of: 0 ... 10)) { lines in
            let summary = cardSummary(of: lines.joined(separator: "\n")) ?? ""
            #expect(!summary.split(separator: "\n").contains { isDecoration(String($0)) })
        }
    }

    @Test func `is always part of the readable text`() async {
        await propertyCheck(input: replyLine.array(of: 0 ... 10)) { lines in
            let message = lines.joined(separator: "\n")
            let readable = (readableText(of: message) ?? "").split(separator: "\n", omittingEmptySubsequences: false)
            let trimmedReadable = readable.map { String(trimmed($0)) }.joined(separator: "\n")
            #expect(trimmedReadable.contains(cardSummary(of: message) ?? ""))
        }
    }

    @Test func `is never blank`() async {
        await propertyCheck(input: replyLine.array(of: 0 ... 10)) { lines in
            let summary = cardSummary(of: lines.joined(separator: "\n"))
            #expect(summary.map { !isBlank($0) } ?? true)
        }
    }

    @Test func `drops a rule around any short label`() async {
        let word = Gen.element(of: ["Results", "Step", "2", "of", "5", "Notes", "Summary", "Next"]).compactMap(\.self)
        await propertyCheck(input: word.array(of: 0 ... 4)) { words in
            #expect(cardSummary(of: "Done.\n━━━ \(words.joined(separator: " ")) ━━━") == "Done.")
        }
    }
}

/// Lines agent replies are made of, decoration and markdown included.
private let replyLine = Gen.oneOf(
    Gen.always("━━━ Results ━━━"),
    Gen.always("=== Step 2 of 5 ==="),
    Gen.always("---"),
    Gen.always("* * *"),
    Gen.always("**━━━ Plan ━━━**"),
    Gen.always("`---`"),
    Gen.always(""),
    Gen.always("   "),
    Gen.always("## Heading"),
    Gen.always("```"),
    Gen.always("Plain prose."),
    Gen.always("Ready to ship?"),
    Gen.always("A **bold** [link](https://example.com) and `code`."),
    Gen.always("1. Option"),
    Gen.always("  - detail"),
    Gen.always("__init__.py and snake_case"),
)
