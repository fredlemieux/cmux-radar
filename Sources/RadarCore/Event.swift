public import Foundation

/// Something that happened, already decoded from cmux (events, Feed, notifications, state files).
///
/// The adapters that turn cmux frames into these live outside the reducer, so the reducer stays a
/// pure function of `(state, event)`.
public enum RadarEvent: Equatable, Sendable {
    /// `agent.hook.UserPromptSubmit`: the user sent a prompt; the agent is working.
    case promptSubmitted(SessionContext, stamp: Stamp)
    /// `agent.hook.PreToolUse` or a Feed `toolUse` item: the agent is working.
    case toolStarted(SessionContext, stamp: Stamp)
    /// `agent.hook.PermissionRequest`, `AskUserQuestion` or `ExitPlanMode` (phase `received`), with
    /// the text read from its Feed item (`permissionRequest`, `question` or `exitPlan`).
    case decisionRequested(SessionContext, PendingDecision, stamp: Stamp)
    /// `feed.item.completed` with status `resolved`, or `feed.item.resolved`. Feed keys these by
    /// request id, so the reducer finds the session holding it.
    case decisionResolved(requestID: String, stamp: Stamp)
    /// `agent.hook.Stop` with phase `completed`: the agent finished its turn.
    case stopped(SessionContext, stamp: Stamp)
    /// A cmux "Waiting" notification for a surface: fallback when hooks are missing.
    case waitingNotification(surfaceID: String, stamp: Stamp)
    /// A bootstrap read of `feed.list`: the request ids Feed still holds. Any other open decision
    /// was resolved while Radar wasn't listening (a resume gap) and is closed.
    case decisionsListed(requestIDs: Set<String>, stamp: Stamp)
    /// A complete `system.tree` read: every surface cmux has (ids upper-cased), asked for when the
    /// stream was at `seq`. A session whose surface isn't listed lost its tab without a
    /// `SessionEnd` Radar saw, so it ends.
    case surfacesListed(surfaceIDs: Set<String>, seq: UInt64)
    /// A reply was refused because Radar couldn't confirm the session's agent is in the foreground
    /// of the tab it types into (it exited, was suspended, moved to another tab, or has no record).
    /// The session shows Jump only, unless an event later than `seq` (the session's position when
    /// the check began) already showed the agent in its tab. Every reply checks again regardless.
    case typingRefused(SessionID, seq: UInt64)
    /// `agent.hook.SessionEnd`.
    case sessionEnded(SessionID, stamp: Stamp)
    /// The cmux tab title, from `notification.list`.
    case titleChanged(SessionID, title: String)
    /// Text fetched by the resolver (the event stream redacts it).
    case textResolved(SessionID, lastUserMessage: String?, lastAgentMessage: String?)
    /// The clock moved on: ages waiting sessions to idle and drops long-ended ones.
    case tick(Date)
}
