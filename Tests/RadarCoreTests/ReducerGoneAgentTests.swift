// MUTATION-VERIFIED: see ReducerTests.swift (same subject, Reducer.swift; counted once there)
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

        @Test func `a late Stop never brings the session back`() {
            let gone = reduce(radar(known()), listed(["SURFACE-2"]))
            let next = reduce(gone, .stopped(context("claude-api"), stamp: stamp(20)))
            #expect(next.sessions[api]?.state == .ended)
        }
    }

    struct WhenTheAgentHasExited {
        @Test func `marks the session's agent as exited`() {
            #expect(reduce(radar(known()), .agentExited(api)).sessions[api]?.agentExited == true)
        }

        @Test func `keeps the session's state`() {
            #expect(reduce(radar(known()), .agentExited(api)).sessions[api]?.state == .idle)
        }

        @Test func `ignores an unseen session`() {
            #expect(reduce(RadarState(), .agentExited(api)).sessions.isEmpty)
        }

        @Test func `forgets the mark when a new prompt arrives`() {
            let exited = reduce(radar(known()), .agentExited(api))
            let next = reduce(exited, .promptSubmitted(context("claude-api", surface: "SURFACE-1"), stamp: stamp(20)))
            #expect(next.sessions[api]?.agentExited == false)
        }

        @Test func `forgets the mark when a tool starts, because the agent is running`() {
            let exited = reduce(radar(known(.waiting)), .agentExited(api))
            let next = reduce(exited, .toolStarted(context("claude-api", surface: "SURFACE-1"), stamp: stamp(20)))
            #expect(next.sessions[api]?.agentExited == false)
        }

        @Test func `keeps the mark through a replayed prompt`() {
            let exited = reduce(radar(known()), .agentExited(api))
            let next = reduce(exited, .promptSubmitted(context("claude-api", surface: "SURFACE-1"), stamp: stamp(5)))
            #expect(next.sessions[api]?.agentExited == true)
        }
    }
}
