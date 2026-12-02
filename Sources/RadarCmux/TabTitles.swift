internal import Foundation
public import RadarCore

// Tab titles come from `system.tree`, which lists every workspace and surface with its title
// (ControlCommandCoordinator+System.swift in cmux 0.64.22). `notification.list` only carries a
// `tab_title` for workspaces that have a notification, and that is the workspace's title, shared
// by every pane in it.

struct WireTreeReply: Decodable {
    let result: WireTree?
}

struct WireTree: Decodable {
    let windows: [WireTreeWindow]?
}

struct WireTreeWindow: Decodable {
    let workspaces: [WireTreeWorkspace]?
}

struct WireTreeWorkspace: Decodable {
    let id: String?
    let title: String?
    let panes: [WireTreePane]?
}

struct WireTreePane: Decodable {
    let surfaces: [WireTreeSurface]?
}

struct WireTreeSurface: Decodable {
    let id: String?
    let title: String?
}

/// The titles cmux shows, by upper-cased surface and workspace id (cmux writes ids with
/// `uuidString`, which is upper case; the comparison doesn't rely on it).
public struct TabTitles: Equatable, Sendable {
    public var surfaces: [String: String]
    public var workspaces: [String: String]

    public init(surfaces: [String: String] = [:], workspaces: [String: String] = [:]) {
        self.surfaces = surfaces
        self.workspaces = workspaces
    }
}

/// The titles in a `system.tree` reply, or nil when the call failed.
public func decodeSystemTreeReply(_ line: String) -> TabTitles? {
    guard decodeLine(WireReply.self, from: line)?.succeeded == true, let reply = decodeLine(WireTreeReply.self, from: line) else {
        return nil
    }
    var titles = TabTitles()
    for window in reply.result?.windows ?? [] {
        for workspace in window.workspaces ?? [] {
            note(workspace.title, for: workspace.id, in: &titles.workspaces)
            for pane in workspace.panes ?? [] {
                for surface in pane.surfaces ?? [] {
                    note(surface.title, for: surface.id, in: &titles.surfaces)
                }
            }
        }
    }
    return titles
}

private func note(_ title: String?, for id: String?, in titles: inout [String: String]) {
    if let id, let shown = displayTitle(title ?? "") {
        titles[id.uppercased()] = shown
    }
}

/// The glyphs Claude Code puts in front of its terminal title: `✳` between turns, a spinner while
/// it works. The set cmux itself treats as Claude's spinner (`AgentChatProseScreenExtractor`),
/// plus any Braille pattern, which other CLI spinners use (`TerminalTitleChurnFilter`).
let statusGlyphs: Set<Character> = ["✢", "✶", "✻", "✽", "✳", "·", "∗", "⟢", "✦", "✧", "◐", "◓", "◑", "◒"]

func isStatusGlyph(_ character: Character) -> Bool {
    if statusGlyphs.contains(character) {
        return true
    }
    let braille: ClosedRange<UInt32> = 0x2800 ... 0x28FF
    return character.unicodeScalars.count == 1 && braille.contains(character.unicodeScalars.first?.value ?? 0)
}

/// A tab title as a card shows it: trimmed, without a leading status glyph, nil when nothing is
/// left. The glyph changes with the agent's state, which the card already shows.
public func displayTitle(_ raw: String) -> String? {
    var title = raw.trimmingCharacters(in: .whitespaces)
    if let first = title.first, isStatusGlyph(first), title.dropFirst().first?.isWhitespace != false {
        title = title.dropFirst().trimmingCharacters(in: .whitespaces)
    }
    return title.isEmpty ? nil : title
}

/// A `.titleChanged` for each live session whose tab title differs from the one it shows, in id
/// order. A session takes its surface's title (each Claude session has its own terminal). Only a
/// session without a surface takes its workspace's: cmux titles a workspace after its focused
/// pane, which in a split workspace is another session. Ended sessions are left alone.
public func titleEvents(_ state: RadarState, titles: TabTitles) -> [RadarEvent] {
    var events: [RadarEvent] = []
    for id in state.sessions.keys.sorted() {
        guard let session = state.sessions[id], session.state != .ended else {
            continue
        }
        if let title = tabTitle(of: session, in: titles), title != session.title {
            events.append(.titleChanged(session.id, title: title))
        }
    }
    return events
}

func tabTitle(of session: Session, in titles: TabTitles) -> String? {
    if let surfaceID = session.surfaceID {
        return titles.surfaces[surfaceID.uppercased()]
    }
    if let workspaceID = session.workspaceID {
        return titles.workspaces[workspaceID.uppercased()]
    }
    return nil
}
