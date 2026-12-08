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
    let surfaceIDs: [String]?
    let surfaces: [WireTreeSurface]?

    enum CodingKeys: String, CodingKey {
        case surfaces
        case surfaceIDs = "surface_ids"
    }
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

/// Every surface cmux has, upper-cased, from a `system.tree` reply. Nil unless the read is
/// complete: a failed call, a missing level or a surface without an id says nothing about which
/// tabs closed, and neither does a tree with no surfaces at all.
public func decodeLiveSurfaces(_ line: String) -> Set<String>? {
    guard decodeLine(WireReply.self, from: line)?.succeeded == true,
          let windows = decodeLine(WireTreeReply.self, from: line)?.result?.windows,
          let ids = surfaceIDs(in: windows)
    else {
        return nil
    }
    return ids.isEmpty ? nil : ids
}

func surfaceIDs(in windows: [WireTreeWindow]) -> Set<String>? {
    var ids = Set<String>()
    for window in windows {
        guard let workspaces = window.workspaces else {
            return nil
        }
        for workspace in workspaces {
            guard let panes = workspace.panes, let found = surfaceIDs(in: panes) else {
                return nil
            }
            ids.formUnion(found)
        }
    }
    return ids
}

/// A pane's surfaces, and the ids it lists alongside them. In cmux 0.64.22 both come from the same
/// pane tabs (RemoteTmuxControlTopology.swift), so `surface_ids` adds nothing today; it is merged
/// only so a surface either list names is never taken for closed.
func surfaceIDs(in panes: [WireTreePane]) -> Set<String>? {
    var ids = Set<String>()
    for pane in panes {
        guard let surfaces = pane.surfaces else {
            return nil
        }
        for id in pane.surfaceIDs ?? [] {
            ids.insert(id.uppercased())
        }
        for surface in surfaces {
            guard let id = surface.id else {
                return nil
            }
            ids.insert(id.uppercased())
        }
    }
    return ids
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
    // muter:disable next-line SwapRangeOperator: a half-open range does not fit the declared type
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
