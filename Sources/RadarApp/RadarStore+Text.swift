internal import Foundation
internal import os
internal import RadarCmux
internal import RadarCore

// The text resolver (docs/SPEC.md §2 and §3, "Bootstrap and resume"): what each session last said,
// and its tab title. The event stream redacts both, so they are read from cmux's Claude hook state
// file, the agent's transcript and `system.tree`. When to read and how to parse are pure functions
// in RadarCmux; this file only does the reading. Nothing user-derived is logged.

private let textLog = Logger(subsystem: "cmux-radar", category: "text")

/// What a text read found, for the log line: counts only, never content.
private struct TextCount {
    var live = 0
    var untracked = 0
    var resolved = 0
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

    /// Reads the queued sessions' text, and the tab titles of every live session.
    func resolveQueuedText() async {
        textTask = nil
        let queued = unresolvedText
        unresolvedText = []
        guard !queued.isEmpty else {
            return
        }
        await resolveTitles()
        await resolveText(queued)
    }

    /// A session ended while its read was queued is skipped. Text never changes a session's
    /// state, so a read that lands after it ended can't revive it either (`reduce`).
    private func resolveText(_ queued: Set<SessionID>) async {
        guard let file = await files.hookSessions() else {
            textLog.notice("no claude-hook-sessions.json: cards show no text")
            return
        }
        let paths = transcriptPaths(fromHookSessions: file)
        var count = TextCount()
        for id in queued.sorted() where isLive(id) {
            count.live += 1
            guard let path = paths[id] else {
                count.untracked += 1
                continue
            }
            guard let text = await readTranscript(path) else {
                continue
            }
            apply(.textResolved(id, lastUserMessage: text.lastUserMessage, lastAgentMessage: text.lastAgentMessage))
            count.resolved += text.lastAgentMessage == nil ? 0 : 1
        }
        textLog.notice("resolved text for \(count.resolved, privacy: .public) of \(count.live, privacy: .public) live sessions")
        if count.untracked > 0 {
            textLog.notice("\(count.untracked, privacy: .public) live sessions aren't in claude-hook-sessions.json")
        }
    }

    private func isLive(_ id: SessionID) -> Bool {
        guard let session = state.sessions[id] else {
            return false
        }
        return session.state != .ended
    }

    /// The transcript's last prompt and reply: its last 256 KB, or up to 1 MB when those miss one.
    private func readTranscript(_ path: String) async -> TranscriptText? {
        guard let tail = await files.tail(of: path, bytes: transcriptTailBytes) else {
            return nil
        }
        let text = transcriptText(tail.text)
        guard needsWiderRead(text), !tail.wholeFile, let wider = await files.tail(of: path, bytes: transcriptMaxTailBytes) else {
            return text
        }
        return transcriptText(wider.text)
    }

    /// One `system.tree` call titles every live session. A failed call keeps the titles shown.
    private func resolveTitles() async {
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
        let events = titleEvents(state, titles: titles)
        for event in events {
            apply(event)
        }
        textLog.notice("resolved titles for \(events.count, privacy: .public) sessions")
    }
}
