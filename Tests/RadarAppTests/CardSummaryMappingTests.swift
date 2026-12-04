// MUTATION-VERIFIED: n/a: RadarApp sits outside the mutation scope (scripts/mutate.sh); pinned by these examples
import Foundation
@testable import RadarApp
import RadarCore
import RadarUI
import Testing

private let start = Date(timeIntervalSince1970: 1_795_514_400)

private let reply = """
━━━ Results ━━━

Moved the retry into the client.

1. Ship it
2. Keep testing

Which do you prefer?
"""

private func session(_ message: String?, pending: PendingDecision? = nil) -> Session {
    var session = Session(
        context: SessionContext(id: SessionID("claude-summary"), cwd: "/home/tester/code/api", workspaceID: "W1", surfaceID: "S1"),
        state: .waiting,
        at: Stamp(seq: 1, time: start),
    )
    session.lastAgentMessage = message
    session.pending = pending
    session.pendingSince = pending.map { _ in start }
    return session
}

private func card(_ session: Session, digests: [SessionID: ReplyDigest] = [:]) -> SessionCardModel? {
    cardModel(session, now: start, home: "/home/tester", policy: .standard, digests: digests)
}

private func state(_ sessions: Session...) -> RadarState {
    var state = RadarState()
    for session in sessions {
        state.sessions[session.id] = session
    }
    return state
}

/// Counts the replies it derives.
@MainActor
private final class Derivations {
    var count = 0

    func cache() -> ReplyDigestCache {
        ReplyDigestCache { message in
            self.count += 1
            return replyDigest(of: message)
        }
    }
}

enum CardSummaryMappingTests {
    struct WithAReply {
        @Test func `summarises the reply by its closing question`() {
            #expect(card(session(reply))?.summary == "Which do you prefer?")
        }

        @Test func `offers the readable reply as the detail`() {
            #expect(card(session(reply))?
                .detail == [DetailBlock("Moved the retry into the client.\n\n1. Ship it\n2. Keep testing\n\nWhich do you prefer?")])
        }

        @Test func `offers the list above the closing line as chips`() {
            #expect(card(session(reply))?.replies.map(\.label) == ["Ship it", "Keep testing"])
        }

        @Test func `uses the summary line when one matches`() throws {
            let rule = try SummaryLine(pattern: "^Moved")
            let digests = [SessionID("claude-summary"): replyDigest(of: reply, summaryLine: rule)]
            #expect(card(session(reply), digests: digests)?.summary == "the retry into the client.")
        }

        @Test func `keeps chips under a closing question off the keyboard`() {
            #expect(card(session(reply))?.repliesHaveShortcuts == false)
        }

        @Test func `lets the keyboard send chips from a list that ends the reply`() {
            #expect(card(session("Which one?\n\n1. Ship it\n2. Keep testing"))?.repliesHaveShortcuts == true)
        }

        @Test func `lets the keyboard answer an open question`() {
            let question = PendingDecision.question(
                requestID: "q1",
                questions: [Question(prompt: "Which?", options: [QuestionOption(id: "a", label: "A")])],
            )
            #expect(card(session(reply, pending: question))?.repliesHaveShortcuts == true)
        }

        @Test func `shows code in the detail as code`() {
            #expect(card(session("Run this?\n```\nmake deploy\n```"))?.detail.last == DetailBlock("make deploy", isCode: true))
        }
    }

    struct WithoutAReply {
        @Test func `has no summary`() {
            #expect(card(session(nil))?.summary == nil)
        }

        @Test func `has no detail`() {
            #expect(card(session(nil))?.detail == [])
        }
    }

    struct WithAPermission {
        private let asking = session(reply, pending: .permission(requestID: "r1", tool: "Bash", input: "make test"))

        @Test func `summarises the request instead of the reply`() {
            #expect(card(asking)?.summary == "Asking to use Bash.")
        }

        @Test func `has no detail to expand`() {
            #expect(card(asking)?.detail == [])
        }
    }
}

enum ReplyDigestCacheTests {
    @MainActor
    struct WhenTheReplyIsUnchanged {
        @Test func `derives it once across builds`() {
            let derivations = Derivations()
            let cache = derivations.cache()
            _ = cache.digests(for: state(session(reply)))
            _ = cache.digests(for: state(session(reply)))
            #expect(derivations.count == 1)
        }
    }

    @MainActor
    struct WhenTheReplyChanges {
        @Test func `derives it again`() {
            let derivations = Derivations()
            let cache = derivations.cache()
            _ = cache.digests(for: state(session(reply)))
            _ = cache.digests(for: state(session("Done.")))
            #expect(derivations.count == 2)
        }

        @Test func `returns the new digest`() {
            let cache = Derivations().cache()
            _ = cache.digests(for: state(session(reply)))
            #expect(cache.digests(for: state(session("Done.")))[SessionID("claude-summary")]?.summary == "Done.")
        }
    }

    @MainActor
    struct WhenASessionGoes {
        @Test func `forgets it`() {
            let derivations = Derivations()
            let cache = derivations.cache()
            _ = cache.digests(for: state(session(reply)))
            _ = cache.digests(for: state())
            _ = cache.digests(for: state(session(reply)))
            #expect(derivations.count == 2)
        }
    }

    @MainActor
    struct WithoutAReply {
        @Test func `skips the session`() {
            #expect(Derivations().cache().digests(for: state(session(nil))).isEmpty)
        }
    }
}

enum SummaryLineSettingTests {
    struct WhenUnset {
        @Test func `has no rule`() {
            #expect(loadSummaryLine(nil) {} == nil)
        }

        @Test func `has no rule for an empty pattern`() {
            #expect(loadSummaryLine("") {} == nil)
        }
    }

    struct WhenValid {
        @Test func `has a rule`() {
            #expect(loadSummaryLine("TL;DR:") {} != nil)
        }

        @Test func `raises no notice`() {
            var noticed = false
            _ = loadSummaryLine("TL;DR:") { noticed = true }
            #expect(!noticed)
        }
    }

    struct WhenInvalid {
        @Test func `falls back to the built-in rule`() {
            #expect(loadSummaryLine("(unclosed") {} == nil)
        }

        @Test func `raises a notice`() {
            var noticed = false
            _ = loadSummaryLine("(unclosed") { noticed = true }
            #expect(noticed)
        }
    }
}
