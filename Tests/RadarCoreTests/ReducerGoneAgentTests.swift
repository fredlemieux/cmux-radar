// MUTATION-VERIFIED: killed 4/4 mutants on 2026-12-04 (Inferred.swift); Reducer.swift is counted in ReducerTests.swift
import Foundation
@testable import RadarCore
import Testing

private let api = SessionID("claude-api")

/// A session at stream position 10 with its last activity at the epoch, so tests can tell the
/// stream position from the clock.
private func known(_ state: SessionState = .idle, surface: String? = "SURFACE-1") -> Session {
    var known = session("claude-api", state, surface: surface)
    known.lastSeq = 10
    return known
}

/// `system.tree` listed these surfaces, read when the stream was at `seq`.
private func listed(_ surfaceIDs: Set<String>, seq: UInt64 = 10) -> RadarEvent {
    .surfacesListed(surfaceIDs: surfaceIDs, seq: seq)
}

/// Agents Radar can no longer reach: a closed tab, or an agent process that has exited.
enum ReducerGoneAgentTests {
    struct WhenTheTabsAreListed {
        @Test func `ends a session whose tab is no longer listed`() {
            let next = reduce(radar(known()), listed(["SURFACE-2"]))
            #expect(next.sessions[api]?.state == .ended)
        }

        @Test func `keeps a session whose tab is listed`() {
            let next = reduce(radar(known()), listed(["SURFACE-1"]))
            #expect(next.sessions[api]?.state == .idle)
        }

        @Test func `matches a lower-case surface id against the upper-case listing`() {
            let next = reduce(radar(known(surface: "surface-1")), listed(["SURFACE-1"]))
            #expect(next.sessions[api]?.state == .idle)
        }

        @Test func `leaves a session without a surface alone`() {
            let next = reduce(radar(known(surface: nil)), listed(["SURFACE-2"]))
            #expect(next.sessions[api]?.state == .idle)
        }

        @Test func `leaves a session that moved on after the listing was asked for`() {
            let next = reduce(radar(known()), listed(["SURFACE-2"], seq: 9))
            #expect(next.sessions[api]?.state == .idle)
        }

        @Test func `ends a session last seen at the listing's own position`() {
            let next = reduce(radar(known()), listed(["SURFACE-2"], seq: 10))
            #expect(next.sessions[api]?.state == .ended)
        }

        @Test func `drops the open decision of a session it ends`() {
            var asking = known(.needsPermission)
            asking.pending = permission
            asking.pendingSince = epoch
            #expect(reduce(radar(asking), listed(["SURFACE-2"])).sessions[api]?.pending == nil)
        }

        @Test func `drops when the open decision arrived`() {
            var asking = known(.needsPermission)
            asking.pending = permission
            asking.pendingSince = epoch
            #expect(reduce(radar(asking), listed(["SURFACE-2"])).sessions[api]?.pendingSince == nil)
        }

        @Test func `keeps the last activity time, because Radar can't tell when the tab closed`() {
            let next = reduce(radar(known()), listed(["SURFACE-2"], seq: 50))
            #expect(next.sessions[api]?.updatedAt == epoch)
        }

        @Test func `takes the read's stream position`() {
            let next = reduce(radar(known()), listed(["SURFACE-2"], seq: 50))
            #expect(next.sessions[api]?.lastSeq == 50)
        }

        @Test func `revives the session when a new prompt arrives`() {
            let gone = reduce(radar(known()), listed(["SURFACE-2"]))
            let next = reduce(gone, .promptSubmitted(context("claude-api", surface: "SURFACE-2"), stamp: stamp(20)))
            #expect(next.sessions[api]?.state == .working)
        }

        @Test func `a revived session types into the tab it resumed in`() {
            let gone = reduce(radar(known()), listed(["SURFACE-2"]))
            let next = reduce(gone, .promptSubmitted(context("claude-api", surface: "SURFACE-2"), stamp: stamp(20)))
            #expect(next.sessions[api]?.surfaceID == "SURFACE-2")
        }

        @Test func `a tool after the read brings the session back, because the agent is evidently there`() {
            let gone = reduce(radar(known()), listed(["SURFACE-2"]))
            let next = reduce(gone, .toolStarted(context("claude-api", surface: "SURFACE-1"), stamp: stamp(20)))
            #expect(next.sessions[api]?.state == .working)
        }

        @Test func `a decision after the read brings the session back asking`() {
            let gone = reduce(radar(known()), listed(["SURFACE-2"]))
            let next = reduce(gone, .decisionRequested(context("claude-api", surface: "SURFACE-1"), permission, stamp: stamp(20)))
            #expect(next.sessions[api]?.state == .needsPermission)
        }

        @Test func `a Stop after the read brings the session back waiting`() {
            let gone = reduce(radar(known()), listed(["SURFACE-2"]))
            let next = reduce(gone, .stopped(context("claude-api", surface: "SURFACE-1"), stamp: stamp(20)))
            #expect(next.sessions[api]?.state == .waiting)
        }

        @Test func `a Stop from the read's own position never brings the session back`() {
            let gone = reduce(radar(known()), listed(["SURFACE-2"], seq: 15))
            let next = reduce(gone, .stopped(context("claude-api", surface: "SURFACE-1"), stamp: stamp(15)))
            #expect(next.sessions[api]?.state == .ended)
        }

        @Test func `leaves a session that already ended alone, so only a prompt revives it`() {
            let ended = reduce(radar(known()), .sessionEnded(api, stamp: stamp(10)))
            let missing = reduce(ended, listed(["SURFACE-2"], seq: 12))
            let next = reduce(missing, .toolStarted(context("claude-api", surface: "SURFACE-1"), stamp: stamp(20)))
            #expect(next.sessions[api]?.state == .ended)
        }

        @Test func `a session that ended itself ignores a later tool`() {
            let ended = reduce(radar(known()), .sessionEnded(api, stamp: stamp(10)))
            let next = reduce(ended, .toolStarted(context("claude-api", surface: "SURFACE-1"), stamp: stamp(20)))
            #expect(next.sessions[api]?.state == .ended)
        }
    }

    struct WhenTypingIsRefused {
        @Test func `blocks typing into the session`() {
            #expect(reduce(radar(known()), .typingRefused(api, seq: 10)).sessions[api]?.typingBlocked == true)
        }

        @Test func `keeps the session's state`() {
            #expect(reduce(radar(known()), .typingRefused(api, seq: 10)).sessions[api]?.state == .idle)
        }

        @Test func `ignores an unseen session`() {
            #expect(reduce(RadarState(), .typingRefused(api, seq: 10)).sessions.isEmpty)
        }

        @Test func `leaves a session that was heard from during the check`() {
            #expect(reduce(radar(known()), .typingRefused(api, seq: 9)).sessions[api]?.typingBlocked == false)
        }

        @Test func `unblocks when the agent is heard from its own tab`() {
            let blocked = reduce(radar(known()), .typingRefused(api, seq: 10))
            let next = reduce(blocked, .promptSubmitted(context("claude-api", surface: "SURFACE-1"), stamp: stamp(20)))
            #expect(next.sessions[api]?.typingBlocked == false)
        }

        @Test func `unblocks whatever the case of the surface id`() {
            let blocked = reduce(radar(known()), .typingRefused(api, seq: 10))
            let next = reduce(blocked, .toolStarted(context("claude-api", surface: "surface-1"), stamp: stamp(20)))
            #expect(next.sessions[api]?.typingBlocked == false)
        }

        @Test func `keeps the block through an event that names no surface`() {
            let blocked = reduce(radar(known(.waiting)), .typingRefused(api, seq: 10))
            let next = reduce(blocked, .toolStarted(context("claude-api", surface: nil), stamp: stamp(20)))
            #expect(next.sessions[api]?.typingBlocked == true)
        }

        @Test func `keeps the block through a replayed prompt`() {
            let blocked = reduce(radar(known()), .typingRefused(api, seq: 10))
            let next = reduce(blocked, .promptSubmitted(context("claude-api", surface: "SURFACE-1"), stamp: stamp(5)))
            #expect(next.sessions[api]?.typingBlocked == true)
        }
    }

    /// `claude --resume` in another tab: the session's hooks now come from a tab Radar won't type into.
    struct WhenTheSessionResumesInAnotherTab {
        @Test func `blocks typing into the old tab`() {
            let next = reduce(radar(known(.waiting)), .promptSubmitted(context("claude-api", surface: "SURFACE-2"), stamp: stamp(20)))
            #expect(next.sessions[api]?.typingBlocked == true)
        }

        @Test func `keeps the old tab as the session's surface`() {
            let next = reduce(radar(known(.waiting)), .promptSubmitted(context("claude-api", surface: "SURFACE-2"), stamp: stamp(20)))
            #expect(next.sessions[api]?.surfaceID == "SURFACE-1")
        }

        @Test func `never brings back the reply field once its turn ends`() {
            let refused = reduce(radar(known(.waiting)), .typingRefused(api, seq: 10))
            let resumed = reduce(refused, .promptSubmitted(context("claude-api", surface: "SURFACE-2"), stamp: stamp(20)))
            let next = reduce(resumed, .stopped(context("claude-api", surface: "SURFACE-2"), stamp: stamp(30)))
            #expect(next.sessions[api].map { isAllowed(.reply("ok"), on: $0, now: epoch) } == false)
        }
    }
}
