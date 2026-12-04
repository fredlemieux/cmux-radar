internal import Foundation
internal import os
internal import RadarCore
internal import RadarUI

// Card summaries beyond `summary(of:)` in CardMapping: the per-reply digest cache, the expanded
// text, and the optional summary-line setting (README, Card summaries), read once at launch:
//
//     defaults write RadarApp summaryLine -string 'TL;DR:'

/// The UserDefaults key holding the summary-line pattern.
nonisolated let summaryLineKey = "summaryLine"

/// The summary-line rule for `pattern`. Unset or empty: nil, and cards use the built-in rule. A
/// pattern that doesn't compile is nil too, and `onInvalid` is called so the app can say so.
nonisolated func loadSummaryLine(_ pattern: String?, onInvalid: () -> Void) -> SummaryLine? {
    guard let pattern, !pattern.isEmpty else {
        return nil
    }
    do {
        return try SummaryLine(pattern: pattern)
    } catch {
        onInvalid()
        return nil
    }
}

/// The rule from the user's defaults. An invalid pattern is logged without its content (it's the
/// user's own text) and the built-in rule is used.
func summaryLineFromDefaults(_ defaults: UserDefaults = .standard) -> SummaryLine? {
    loadSummaryLine(defaults.string(forKey: summaryLineKey)) {
        Logger(subsystem: "cmux-radar", category: "settings")
            .notice("summaryLine is not a valid regular expression; using the built-in summary rule")
    }
}

/// Derives each session's reply digest (summary, detail, chips) once per reply, so building cards,
/// which happens several times a second, only copies strings. The user's summary-line pattern
/// runs here too: once per reply, never per render.
final class ReplyDigestCache {
    private let derive: (String) -> ReplyDigest
    private var entries: [SessionID: (message: String, digest: ReplyDigest)] = [:]

    convenience init(summaryLine: SummaryLine?) {
        self.init { replyDigest(of: $0, summaryLine: summaryLine) }
    }

    init(derive: @escaping (String) -> ReplyDigest) {
        self.derive = derive
    }

    /// The digest of each session's last reply, deriving only replies not seen before. Sessions
    /// that are gone, or have no reply, are forgotten.
    func digests(for state: RadarState) -> [SessionID: ReplyDigest] {
        var kept: [SessionID: (message: String, digest: ReplyDigest)] = [:]
        var digests: [SessionID: ReplyDigest] = [:]
        for (id, session) in state.sessions {
            guard let message = session.lastAgentMessage else {
                continue
            }
            let cached = entries[id].flatMap { $0.message == message ? $0.digest : nil }
            let digest = cached ?? derive(message)
            kept[id] = (message, digest)
            digests[id] = digest
        }
        entries = kept
        return digests
    }
}

/// The digest of `session`'s last reply: the cached one, else derived now (without a summary line).
nonisolated func digest(of session: Session, in digests: [SessionID: ReplyDigest]) -> ReplyDigest? {
    guard let message = session.lastAgentMessage else {
        return nil
    }
    return digests[session.id] ?? replyDigest(of: message)
}

/// The whole reply, readable, for a card whose summary comes from it; empty for a permission or
/// plan, whose details the card already shows.
nonisolated func detail(of session: Session, digest: ReplyDigest?) -> [DetailBlock] {
    var blocks: [DetailBlock] = []
    switch session.pending {
    case .permission?, .plan?:
        blocks = []
    case .question?, nil:
        for block in digest?.detail ?? [] {
            blocks.append(DetailBlock(block.text, isCode: block.isCode))
        }
    }
    return blocks
}

/// ⌘1–9 may send an open question's options and a list that ends the reply; chips inferred from a
/// list under a closing question need a click.
nonisolated func repliesHaveShortcuts(for session: Session, digest: ReplyDigest?) -> Bool {
    if case .question? = session.pending {
        return true
    }
    return !(digest?.repliesUnderQuestion ?? false)
}
