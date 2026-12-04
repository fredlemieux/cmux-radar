internal import Foundation
internal import os
internal import RadarCmux
internal import RadarCore

// The text resolver (docs/SPEC.md §2 and §3, "Bootstrap and resume"): what each session last said,
// and its tab title. The event stream redacts both, so they are read from cmux's Claude hook state
// file, the agent's transcript and `system.tree`. When to read and how to parse are pure functions
// in RadarCmux; the reading and parsing run off the main actor (`CmuxStateReader`), and this file
// only applies the results. Nothing user-derived is logged.

private let textLog = Logger(subsystem: "cmux-radar", category: "text")

/// What a text read found, for the log line: counts only, never content.
private struct TextCount {
    var live = 0
    var withReply = 0
    var withoutReply = 0
    var unreadable = 0
    var untracked = 0
    var endedDuringRead = 0

    var summary: String {
        "\(live) live: \(withReply) with a reply, \(withoutReply) without, \(unreadable) unreadable, "
            + "\(untracked) not in claude-hook-sessions.json, \(endedDuringRead) ended during the read"
    }
}

extension RadarStore {
    /// Queues sessions for a read. The read waits `textDelay`, so a burst of events (a launch
    /// replay, a busy turn) costs one read per session, not one per event.
    func queueText(_ ids: Set<SessionID>) {
        guard !ids.isEmpty else {
            return
        }
        unresolvedText.formUnion(ids)
        guard textTask == nil else {
            return
        }
        let delay = textDelay
        textTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            await self?.resolveQueuedText()
        }
    }

    /// Reads the queued sessions' text, and the tab titles of every live session, until nothing
    /// is queued. One pass runs at a time: a session queued during a pass is read again after the
    /// read in flight, so an older read can never land after a newer one.
    func resolveQueuedText() async {
        guard !resolvingText else {
            return
        }
        resolvingText = true
        while !unresolvedText.isEmpty {
            let queued = unresolvedText
            unresolvedText = []
            await resolveTitles()
            await resolveText(queued)
        }
        resolvingText = false
        textTask = nil
    }

    /// A session that ended before or during its read is skipped: text never changes an ended
    /// session. A session the state file doesn't list is remembered (`untrackedText`), so
    /// bootstrap and gap passes stop re-queuing it until it is listed again.
    private func resolveText(_ queued: Set<SessionID>) async {
        guard let paths = await files.transcriptPaths() else {
            textLog.notice("no claude-hook-sessions.json: cards show no text")
            return
        }
        var count = TextCount()
        for id in queued.sorted() where isLive(id) {
            count.live += 1
            guard let path = paths[id] else {
                count.untracked += 1
                untrackedText.insert(id)
                continue
            }
            untrackedText.remove(id)
            guard let text = await files.transcriptText(at: path) else {
                count.unreadable += 1
                continue
            }
            guard isLive(id) else {
                count.endedDuringRead += 1
                continue
            }
            apply(.textResolved(id, lastUserMessage: text.lastUserMessage, lastAgentMessage: text.lastAgentMessage))
            if text.lastAgentMessage == nil {
                count.withoutReply += 1
            } else {
                count.withReply += 1
            }
        }
        textLog.notice("text: \(count.summary, privacy: .public)")
    }

    private func isLive(_ id: SessionID) -> Bool {
        guard let session = state.sessions[id] else {
            return false
        }
        return session.state != .ended
    }

    /// One `system.tree` call titles every live session and ends those whose tab is gone. A failed
    /// or incomplete read changes nothing. The read is pinned to the stream position it was asked
    /// at, so a session that appears while it is in flight is never judged by it, and it is dropped
    /// if cmux restarted or Radar bootstrapped meanwhile (`treeGeneration`).
    private func resolveTitles() async {
        let asOf = state.sessions.values.map(\.lastSeq).max() ?? 0
        let generation = treeGeneration
        let line: String
        do {
            line = try await client.call(systemTreeRequest())
        } catch {
            textLog.error("system.tree failed, keeping titles: \(String(describing: error), privacy: .public)")
            return
        }
        guard let titles = decodeSystemTreeReply(line) else {
            textLog.error("system.tree unreadable, keeping titles: \(String(describing: decodeReply(line)), privacy: .private)")
            return
        }
        if generation == treeGeneration {
            endClosedTabs(decodeLiveSurfaces(line), asOf: asOf)
        } else {
            textLog.notice("system.tree predates a cmux restart or bootstrap, keeping every session")
        }
        let events = titleEvents(state, titles: titles)
        for event in events {
            apply(event)
        }
        textLog.notice("resolved titles for \(events.count, privacy: .public) sessions")
    }

    /// Ends every session whose surface a complete tree read no longer lists (docs/SPEC.md §3).
    private func endClosedTabs(_ surfaces: Set<String>?, asOf seq: UInt64) {
        guard let surfaces else {
            textLog.notice("system.tree incomplete, keeping every session")
            return
        }
        let before = liveSessionIDs(state)
        apply(.surfacesListed(surfaceIDs: surfaces, seq: seq))
        let hidden = before.subtracting(liveSessionIDs(state)).count
        if hidden > 0 {
            textLog.notice("hid \(hidden, privacy: .public) sessions whose tab is closed")
        }
    }
}
