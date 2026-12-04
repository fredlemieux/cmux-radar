// MUTATION-VERIFIED: killed 15/15 mutants on 2026-12-04 (CardSummary.swift); Muter killed 10, the 5 it reported as survived fail these tests when applied by hand
@testable import RadarCore
import Testing

struct SummaryLineTests {
    @Test func `rejects an invalid pattern`() {
        #expect(throws: (any Error).self) { try SummaryLine(pattern: "(unclosed") }
    }

    @Test func `uses the matching line without its prefix`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        #expect(cardSummary(of: replyWithSummaryLine, summaryLine: rule) == "validation now happens once, at the boundary.")
    }

    @Test func `matches after markdown is dropped`() throws {
        let rule = try SummaryLine(pattern: "^Summary:")
        #expect(cardSummary(of: "**Summary:** shipped.\n\nMore text.", summaryLine: rule) == "shipped.")
    }

    @Test func `uses the last matching line`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        #expect(cardSummary(of: "TL;DR: first\nTL;DR: second\nEnd.", summaryLine: rule) == "second")
    }

    @Test func `skips a matching line with nothing after the prefix`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        #expect(cardSummary(of: "TL;DR: kept\nTL;DR:\nEnd.", summaryLine: rule) == "kept")
    }

    @Test func `falls back to the last paragraph when no line matches`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        #expect(cardSummary(of: "Intro.\n\nThe end.", summaryLine: rule) == "The end.")
    }

    @Test func `ignores a match before the last 4 KB`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        let filler = String(repeating: "x", count: 400)
        let message = "TL;DR: early\n" + Array(repeating: filler, count: 11).joined(separator: "\n") + "\n\nEnd."
        #expect(cardSummary(of: message, summaryLine: rule) == "End.")
    }

    @Test func `skips a line over the length cap`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        let message = "TL;DR: " + String(repeating: "x", count: 600) + "\n\nEnd."
        #expect(cardSummary(of: message, summaryLine: rule) == "End.")
    }

    @Test func `matches a line at the length cap`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        let message = "TL;DR: " + String(repeating: "x", count: 505) + "\nEnd."
        #expect(cardSummary(of: message, summaryLine: rule)?.count == 505)
    }

    @Test func `ignores a match inside fenced code`() throws {
        let rule = try SummaryLine(pattern: "TL;DR:")
        #expect(cardSummary(of: "```\nTL;DR: code\n```\nThe end.", summaryLine: rule) == "The end.")
    }
}
