// MUTATION-VERIFIED: killed 15/15 mutants on 2026-12-04 (CardSummary.swift); Muter killed 10, the 5 it reported as survived fail these tests when applied by hand
@testable import RadarCore
import Testing

struct ReadableTextTests {
    @Test func `has no text without a message`() {
        #expect(readableText(of: nil) == nil)
    }

    @Test func `has no text for decoration only`() {
        #expect(readableText(of: "---\n━━━━━━") == nil)
    }

    @Test func `drops decoration and keeps the prose`() {
        #expect(readableText(of: "━━━ Investigation ━━━\nLooking.\n\n=== Step 2 of 5 ===\nDone.") == "Looking.\n\nDone.")
    }

    @Test func `collapses runs of blank lines into one`() {
        #expect(readableText(of: "One.\n\n\n\nTwo.") == "One.\n\nTwo.")
    }

    @Test func `keeps indentation`() {
        #expect(readableText(of: "List:\n  - nested") == "List:\n  - nested")
    }

    @Test func `drops trailing blank lines`() {
        #expect(readableText(of: "One.\n\n") == "One.")
    }

    @Test func `drops trailing whitespace`() {
        #expect(readableText(of: "Done.   ") == "Done.")
    }

    @Test func `sets a heading apart from the text under it`() {
        #expect(readableText(of: "# Plan\nStep one.") == "Plan\n\nStep one.")
    }
}

struct ReadableBlocksTests {
    @Test func `keeps fenced code as its own block`() {
        #expect(readableBlocks(readableLines(commandToApprove)) == [
            ReplyBlock(text: "Run this?", isCode: false),
            ReplyBlock(text: "make deploy", isCode: true),
        ])
    }

    @Test func `keeps code as written`() {
        #expect(readableBlocks(readableLines("```\n  **x**  [a](b)\n```")) == [ReplyBlock(text: "  **x**  [a](b)", isCode: true)])
    }

    @Test func `keeps blank lines inside code`() {
        #expect(readableBlocks(readableLines("```\na\n\nb\n```")).first?.text == "a\n\nb")
    }

    @Test func `drops an empty code block`() {
        #expect(readableBlocks(readableLines("Before.\n```\n```\nAfter.")) == [ReplyBlock(text: "Before.\n\nAfter.", isCode: false)])
    }

    @Test func `starts a prose block after code`() {
        #expect(readableBlocks(readableLines("```\nx\n```\nAfter.")).last == ReplyBlock(text: "After.", isCode: false))
    }
}

struct ReplyDigestTests {
    @Test func `summarises the reply`() {
        #expect(replyDigest(of: optionsWithClosingLine).summary == "Which do you prefer?")
    }

    @Test func `offers the reply's chips`() {
        #expect(replyDigest(of: optionsWithClosingLine).replies.map(\.number) == [1, 2])
    }

    @Test func `marks chips under a closing question`() {
        #expect(replyDigest(of: optionsWithClosingLine).repliesUnderQuestion)
    }

    @Test func `doesn't mark chips from a list that ends the reply`() {
        #expect(!replyDigest(of: questionAboveOptions).repliesUnderQuestion)
    }

    @Test func `details the whole reply`() {
        #expect(replyDigest(of: commandToApprove).detail.count == 2)
    }

    @Test func `has no detail when it would repeat the summary`() {
        #expect(replyDigest(of: "All done.").detail.isEmpty)
    }

    @Test func `uses the summary line`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        #expect(replyDigest(of: replyWithSummaryLine, summaryLine: rule).summary == "validation now happens once, at the boundary.")
    }
}
