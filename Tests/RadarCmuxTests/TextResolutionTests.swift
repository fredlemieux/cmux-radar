// MUTATION-VERIFIED: killed 6/6 mutants on 2026-12-02 (TextResolution.swift)
import Foundation
import RadarCmux
import RadarCore
import Testing

private let api = SessionID("claude-api")
private let web = SessionID("claude-web")

private func live(_ id: SessionID, _ state: SessionState = .working) -> Session {
    Session(context: SessionContext(id: id, cwd: cwd, surfaceID: surfaceID), state: state, at: Stamp(seq: 1, time: occurred))
}

private func radar(_ sessions: Session...) -> RadarState {
    RadarState(sessions: Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) }))
}

private let stopStamp = Stamp(seq: 5, time: occurred)

private func needing(_ event: RadarEvent, from before: RadarState) -> Set<SessionID> {
    sessionsNeedingText(after: event, from: before, to: reduce(before, event))
}

enum TextResolutionTests {
    struct WhichSessionsAreRead {
        @Test func `a session seen for the first time`() {
            let event = RadarEvent.promptSubmitted(SessionContext(id: api, cwd: cwd), stamp: stopStamp)
            #expect(needing(event, from: RadarState()) == [api])
        }

        @Test func `not a known session that keeps working`() {
            let event = RadarEvent.toolStarted(SessionContext(id: api, cwd: cwd), stamp: stopStamp)
            #expect(needing(event, from: radar(live(api))).isEmpty)
        }

        @Test func `a session whose turn just ended`() {
            let event = RadarEvent.stopped(SessionContext(id: api, cwd: cwd), stamp: stopStamp)
            #expect(needing(event, from: radar(live(api), live(web))) == [api])
        }

        @Test func `not a Stop for a session Radar hasn't seen`() {
            let event = RadarEvent.stopped(SessionContext(id: api, cwd: cwd), stamp: stopStamp)
            #expect(needing(event, from: RadarState()).isEmpty)
        }

        @Test func `not an ended session, even when a late Stop arrives`() {
            let event = RadarEvent.stopped(SessionContext(id: api, cwd: cwd), stamp: stopStamp)
            #expect(needing(event, from: radar(live(api, .ended))).isEmpty)
        }

        @Test func `not a session the event ends`() {
            #expect(needing(.sessionEnded(api, stamp: stopStamp), from: radar(live(api))).isEmpty)
        }
    }

    struct LiveSessions {
        @Test func `are every session that hasn't ended`() {
            #expect(liveSessionIDs(radar(live(api, .waiting), live(web, .ended))) == [api])
        }
    }
}
