// MUTATION-VERIFIED: killed 7/7 mutants on 2026-12-02 (TabTitles.swift)
import Foundation
import RadarCmux
import RadarCore
import Testing

// A `system.tree` reply, built to `systemTreeWindowPayload` and the workspace, pane and surface
// payloads below it (CmuxControlSocket, ControlCommandCoordinator+System.swift in cmux 0.64.22).
// Ids and titles are made up.

private func surface(_ id: String, _ title: String) -> [String: Any?] {
    ["id": id, "ref": "surface:1", "index": 0, "type": "terminal", "title": title, "focused": false, "tty": nil, "url": nil]
}

private func workspace(_ id: String, _ title: String, surfaces: [[String: Any?]]) -> [String: Any?] {
    [
        "id": id,
        "ref": "workspace:1",
        "index": 0,
        "title": title,
        "description": nil,
        "selected": true,
        "pinned": false,
        "panes": [["id": "PANE-1", "index": 0, "focused": true, "surface_count": surfaces.count, "surfaces": surfaces]],
    ]
}

private func treeReply(_ workspaces: [[String: Any?]]) -> String {
    json(["id": "1", "ok": true, "result": ["active": nil, "caller": nil, "windows": [["id": "WINDOW-1", "workspaces": workspaces]]]])
}

private let tree = treeReply([workspace(workspaceID, "Group 1", surfaces: [surface(surfaceID, "✳ Fix the login bug")])])

private func live(_ id: String = sessionID, surface: String? = surfaceID, workspace: String? = workspaceID) -> Session {
    Session(
        context: SessionContext(id: SessionID(id), cwd: cwd, workspaceID: workspace, surfaceID: surface),
        state: .waiting,
        at: Stamp(seq: 1, time: occurred),
    )
}

private func radar(_ sessions: Session...) -> RadarState {
    RadarState(sessions: Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) }))
}

private func titles(surfaces: [String: String] = [:], workspaces: [String: String] = [:]) -> TabTitles {
    TabTitles(surfaces: surfaces, workspaces: workspaces)
}

enum TabTitlesTests {
    struct TheRequest {
        @Test func `asks for the tree of every window`() {
            #expect(systemTreeRequest() == CmuxRequest(method: "system.tree", params: ["all_windows": .bool(true)]))
        }
    }

    struct DecodingTheTree {
        @Test func `reads each surface's title`() {
            #expect(decodeSystemTreeReply(tree)?.surfaces == [surfaceID: "Fix the login bug"])
        }

        @Test func `reads each workspace's title`() {
            #expect(decodeSystemTreeReply(tree)?.workspaces == [workspaceID: "Group 1"])
        }

        @Test func `keys ids in upper case`() {
            let lower = treeReply([workspace("ws-a", "Group 1", surfaces: [surface("sf-a", "Tests")])])
            #expect(decodeSystemTreeReply(lower)?.surfaces["SF-A"] == "Tests")
        }

        @Test func `skips a surface with a blank title`() {
            let blank = treeReply([workspace(workspaceID, "Group 1", surfaces: [surface(surfaceID, " ")])])
            #expect(decodeSystemTreeReply(blank)?.surfaces.isEmpty == true)
        }

        @Test func `reads a reply without windows as no titles`() {
            #expect(decodeSystemTreeReply(#"{"id":"1","ok":true,"result":{}}"#) == TabTitles())
        }

        @Test func `is nil when the call failed`() {
            #expect(decodeSystemTreeReply(#"{"id":"1","ok":false,"error":{"code":"unavailable","message":"busy"}}"#) == nil)
        }
    }

    struct ListingLiveSurfaces {
        @Test func `lists every surface in the tree`() {
            #expect(decodeLiveSurfaces(tree) == [surfaceID])
        }

        @Test func `lists a surface whatever its title`() {
            let blank = treeReply([workspace(workspaceID, "Group 1", surfaces: [surface(surfaceID, " ")])])
            #expect(decodeLiveSurfaces(blank) == [surfaceID])
        }

        @Test func `keys ids in upper case`() {
            let lower = treeReply([workspace("ws-a", "Group 1", surfaces: [surface("sf-a", "Tests")])])
            #expect(decodeLiveSurfaces(lower) == ["SF-A"])
        }

        @Test func `lists a surface only a pane's surface ids name`() {
            let line = #"{"ok":true,"result":{"windows":[{"workspaces":[{"panes":[{"surface_ids":["sf-a"],"surfaces":[]}]}]}]}}"#
            #expect(decodeLiveSurfaces(line) == ["SF-A"])
        }

        @Test func `is nil when the call failed`() {
            #expect(decodeLiveSurfaces(#"{"id":"1","ok":false,"error":{"code":"unavailable","message":"busy"}}"#) == nil)
        }

        @Test func `is nil for a reply without windows`() {
            #expect(decodeLiveSurfaces(#"{"id":"1","ok":true,"result":{}}"#) == nil)
        }

        @Test func `is nil for a tree with no surfaces at all`() {
            #expect(decodeLiveSurfaces(treeReply([workspace(workspaceID, "Group 1", surfaces: [])])) == nil)
        }

        @Test func `is nil when a window lacks its workspaces`() {
            #expect(decodeLiveSurfaces(#"{"ok":true,"result":{"windows":[{"id":"W"}]}}"#) == nil)
        }

        @Test func `is nil when a workspace lacks its panes`() {
            let line = #"{"ok":true,"result":{"windows":[{"workspaces":[{"id":"A"}]}]}}"#
            #expect(decodeLiveSurfaces(line) == nil)
        }

        @Test func `is nil when a pane lacks its surfaces`() {
            let line = #"{"ok":true,"result":{"windows":[{"workspaces":[{"panes":[{"surface_ids":["sf-a"]}]}]}]}}"#
            #expect(decodeLiveSurfaces(line) == nil)
        }

        @Test func `is nil when a surface lacks its id`() {
            let line = #"{"ok":true,"result":{"windows":[{"workspaces":[{"panes":[{"surfaces":[{"title":"T"}]}]}]}]}}"#
            #expect(decodeLiveSurfaces(line) == nil)
        }
    }

    struct DisplayingATitle {
        @Test func `drops Claude Code's status glyph`() {
            #expect(displayTitle("✳ Fix the login bug") == "Fix the login bug")
        }

        @Test func `drops a braille spinner frame`() {
            #expect(displayTitle("\u{2810} Fix the login bug") == "Fix the login bug")
        }

        @Test func `keeps a glyph that isn't followed by a space`() {
            #expect(displayTitle("✳Fix") == "✳Fix")
        }

        @Test func `keeps a title that starts with a one-letter word`() {
            #expect(displayTitle("A new login page") == "A new login page")
        }

        @Test func `keeps an ordinary title`() {
            #expect(displayTitle("~/code/api") == "~/code/api")
        }

        @Test func `trims the whitespace around it`() {
            #expect(displayTitle("  API  ") == "API")
        }

        @Test func `is nil for a glyph alone`() {
            #expect(displayTitle("✳ ") == nil)
        }

        @Test func `is nil for a blank title`() {
            #expect(displayTitle("") == nil)
        }
    }

    struct TitlingSessions {
        @Test func `titles a session after its surface`() {
            let events = titleEvents(radar(live()), titles: titles(surfaces: [surfaceID: "Fix the login bug"]))
            #expect(events == [.titleChanged(SessionID(sessionID), title: "Fix the login bug")])
        }

        @Test func `matches the surface whatever its case`() {
            let events = titleEvents(radar(live(surface: "sf-a")), titles: titles(surfaces: ["SF-A": "Tests"]))
            #expect(events == [.titleChanged(SessionID(sessionID), title: "Tests")])
        }

        @Test func `prefers the surface's title to the workspace's`() {
            let events = titleEvents(radar(live()), titles: titles(surfaces: [surfaceID: "Tests"], workspaces: [workspaceID: "Group 1"]))
            #expect(events == [.titleChanged(SessionID(sessionID), title: "Tests")])
        }

        @Test func `falls back to the workspace's title`() {
            let events = titleEvents(radar(live(surface: nil)), titles: titles(workspaces: [workspaceID: "Group 1"]))
            #expect(events == [.titleChanged(SessionID(sessionID), title: "Group 1")])
        }

        @Test func `doesn't take the workspace's title when its surface is missing`() {
            let events = titleEvents(radar(live()), titles: titles(workspaces: [workspaceID: "Group 1"]))
            #expect(events.isEmpty)
        }

        @Test func `keeps its title when its surface has no usable title`() {
            let blank = treeReply([workspace(workspaceID, "Group 1", surfaces: [surface(surfaceID, "✳ ")])])
            let decoded = decodeSystemTreeReply(blank) ?? TabTitles()
            #expect(titleEvents(radar(live()), titles: decoded).isEmpty)
        }

        @Test func `leaves a session without a known tab alone`() {
            #expect(titleEvents(radar(live()), titles: titles(surfaces: ["OTHER": "Tests"])).isEmpty)
        }

        @Test func `leaves a session without a surface or workspace alone`() {
            #expect(titleEvents(radar(live(surface: nil, workspace: nil)), titles: titles(workspaces: [workspaceID: "Group 1"])).isEmpty)
        }

        @Test func `skips a title the session already has`() {
            var titled = live()
            titled.title = "Tests"
            #expect(titleEvents(radar(titled), titles: titles(surfaces: [surfaceID: "Tests"])).isEmpty)
        }

        @Test func `skips an ended session`() {
            var ended = live()
            ended.state = .ended
            #expect(titleEvents(radar(ended), titles: titles(surfaces: [surfaceID: "Tests"])).isEmpty)
        }

        @Test func `lists sessions in id order`() {
            let state = radar(live("claude-b", surface: "S2"), live("claude-a", surface: "S1"))
            let events = titleEvents(state, titles: titles(surfaces: ["S1": "One", "S2": "Two"]))
            #expect(events == [.titleChanged(SessionID("claude-a"), title: "One"), .titleChanged(SessionID("claude-b"), title: "Two")])
        }
    }
}
