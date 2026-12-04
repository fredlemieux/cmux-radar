# cmux-radar v1 spec

Status: draft. `RadarCore`, the cmux adapter (`RadarCmux`) and a first menu bar app (`RadarApp`) are implemented; the README lists what works today.

## 1. Goal

One place to see every agent session running in cmux, understand what each one is doing or asking, and answer it without switching to its tab.

### v1 scope

- Menu bar popover (Classic skin, default) with a card per session
- `⌥Space` inbox panel (two-pane, keyboard-first)
- Radar skin for the popover
- Answer types: free-text reply, permission (Once / Always / Deny), multiple-choice question, plan approval
- Jump to the session's cmux tab

### Out of scope for v1

- cmux sidebar extension (M5, after the core is stable)
- Skinning the inbox panel and sidebar
- LLM summaries (opt-in, M4)
- Agents other than Claude Code. The data model is agent-agnostic, but v1 is only tested against Claude Code. Codex comes next because cmux already bridges it.

## 2. What cmux gives us

Everything below was verified against **cmux 0.64.22** (`cmux capabilities`, `cmux events`, `cmux rpc`). Socket methods are called via `cmux rpc <method> <json>` or directly over the Unix socket (`$CMUX_SOCKET_PATH`).

| Need | Source | Notes |
|---|---|---|
| Live activity | `events.stream` / `cmux events --category agent --category feed --category notification` | NDJSON frames with `seq`, `name`, `workspace_id`, `surface_id`, `payload`. Resumable via `--after <seq>` / cursor file. Replay buffer 4,096 events; `ack.resume.gap` signals a gap. `seq` is per cmux process: every frame carries a `boot_id`, which changes when cmux restarts (`CmuxEventBus`). |
| Agent lifecycle | `agent.hook.<HookEventName>` events | e.g. `agent.hook.Stop`, `agent.hook.UserPromptSubmit`, `agent.hook.SessionEnd`. Payload has `session_id` (`claude-<uuid>`), `cwd`, `surface_id` (sometimes `null`), `phase` (`received`/`completed`). **Text fields are redacted**; only lengths are included. |
| Pending decisions | `feed.list { pending_only }`, `feed.item.received` / `feed.item.completed` events | Each item has `id`, `kind`, `status`, `workstream_id` (the session id), `cwd`, `created_at`, and, by kind, `request_id`, `tool_name`, `tool_input` (JSON string), `question_prompt`, `question_options` (`id`, `label`, `description`), `questions` (`id`, `header`, `prompt`, `multi_select`, `options`), `plan` (an `exitPlan` item's whole tool input as JSON text), `text`. So the question and command text comes from `feed.list`, not from `workstream.jsonl`. `request_id` embeds the session id and a millisecond timestamp, so it is unique across sessions. Item kinds seen: `permissionRequest`, `question`, `exitPlan`, `stop`, `userPrompt`, `toolUse`, `toolResult`, `sessionStart`, `sessionEnd`. |
| Answering decisions | `feed.permission.reply { request_id, mode }` with mode `once`/`always`/`all`/`bypass`/`deny` (no deny message); `feed.question.reply { request_id, selections: [String] }`; `feed.exit_plan.reply { request_id, mode, feedback? }` with mode `ultraplan`/`bypassPermissions`/`autoAccept`/`manual`/`deny` | Verified in cmux source. Feed holds the agent's hook for up to **120 s**; after that the agent falls back to its own in-terminal prompt. |
| Notifications | `notification.list` | Gives title, subtitle, body, read state, workspace, surface and `tab_title`. That `tab_title` is the workspace's title (`AppDelegate.tabTitle(for:)`), and only workspaces with a notification appear, so it isn't used for names. |
| Tab titles | `system.tree { all_windows: true }` | Every window's workspaces, panes and surfaces, each with its `id` and `title` (`ControlCommandCoordinator+System.swift`). A session is named after its surface's title (each agent has its own terminal), without the status glyph Claude Code puts in front (`✳`, or a spinner frame). A session with a surface keeps its title when that surface is missing or untitled: cmux titles a workspace after its focused pane (`Workspace+TitleOwnership.swift`), which in a split workspace is another session. Only a session without a surface takes its workspace's title. Without `all_windows` only the focused window is listed. |
| Terminal I/O | `surface.read_text`, `surface.send_text`, `surface.send_key` | `send_text` pastes without submitting; follow with `send_key enter`. |
| Jump | `feed.jump`, or focus via `focus-panel` / `open --surface` | |
| Last reply text | `~/.cmuxterm/claude-hook-sessions.json` → the transcript at its `transcriptPath` | The state file is keyed by Claude's own session id; cmux's hook bridge names the workstream `claude-<that id>` (`"\(source)-\(sessionId)"` in the CLI). The stream doesn't carry `transcript_path`. The transcript is Claude Code's JSONL: the last assistant message's text blocks are the last agent message, the last typed prompt is the last user message; tool calls, tool results, thinking, meta and subagent entries are skipped. Radar reads its last 256 KB, then up to 1 MB (what cmux itself reads, `readTranscriptSummary`) when that misses one. `lastBody` is not used: it is a notification body, single-line and cut to 200 characters, usually "Claude is waiting for your input". **Undocumented internal files**; see Risks. |

### Design consequence

The socket gives us identity, timing and state but not the text. The text lives in Feed items and cmux's local state files. `RadarCore` therefore has two inputs: the **event stream** decides *when* something changed, and a **text resolver** fetches *what* it says.

## 3. Session model

```swift
struct Session: Identifiable, Equatable {
    let id: SessionID              // cmux workstream id, e.g. "claude-<uuid>"
    var agent: AgentKind           // .claude, .codex, .other(String)
    var title: String              // cmux tab title, falls back to cwd basename
    var cwd: String
    var workspaceID: String?
    var surfaceID: String?         // nil = can't type into it; jump only
    var state: SessionState
    var lastUserMessage: String?
    var lastAgentMessage: String?  // from the agent's transcript (§2)
    var summary: String?           // M4
    var pending: PendingDecision?
    var updatedAt: Date
}

enum SessionState { case working, waiting, needsPermission, needsAnswer, needsPlanApproval, idle, ended }

enum PendingDecision {
    case permission(requestID: String, tool: String, input: String)
    case question(requestID: String, questions: [Question])
    case plan(requestID: String, plan: String)
}
```

### State transitions (pure reducer)

| Event | New state |
|---|---|
| `agent.hook.UserPromptSubmit`, `agent.hook.PreToolUse`, `feed` `toolUse` | `working` |
| `agent.hook.PermissionRequest` (phase `received`), text from its `feed.list` item (kind `permissionRequest`) | `needsPermission` + `pending` |
| `agent.hook.AskUserQuestion` (phase `received`), text from its `feed.list` item (kind `question`) | `needsAnswer` + `pending` |
| `agent.hook.ExitPlanMode` (phase `received`), text from its `feed.list` item (kind `exitPlan`) | `needsPlanApproval` + `pending` |
| `feed.item.completed` with `result.status` `resolved`, or `feed.item.resolved`, for the pending `request_id` | back to `working`, `pending = nil` |
| `agent.hook.Stop` (phase `completed`) | `waiting` |
| `notification.created` titled "Waiting" for a known surface | `waiting` (fallback when hooks are missing) |
| `waiting` with no activity for > 2 h (configurable) | `idle` |
| `agent.hook.SessionEnd` | `ended`; hidden after 10 min |
| A complete `system.tree` read that no longer lists the session's surface | `ended`, inferred (the tab closed without a `SessionEnd` Radar saw); any later agent event brings it back |
| Pending item older than 120 s with no resolution | state stays, card shows "answer in terminal" and offers Jump |

`reduce(state, event) -> state` is a pure function. Everything else is side effects around it.

Text and titles (`textResolved`, `titleChanged`) only change what a session shows, never its state, and only for a session Radar already has, so a late read can't revive an ended session or make a ghost card. Radar reads a session's transcript when it first sees it, after each `Stop` and after a bootstrap or gap, waiting half a second so a burst of events is read once. One pass runs at a time, so an older read never lands after a newer one. Sessions that ended before or during their read are skipped, and sessions the state file doesn't list are left out of bootstrap and gap passes until it lists them again. Reading and parsing run off the main actor. The same pass re-reads the tab titles.

In code (`Sources/RadarCore`): adapters decode cmux frames into `RadarEvent`s, and `reduce` applies them. Edge rules the table leaves open, because events can be late, replayed (bootstrap, resume gaps) or interleaved by parallel tools:

- **Stale events.** Order comes from the stream's `seq`, never the clock. Hooks, Feed and notifications stamp their times at different moments, and one source's clock can be skewed. An event from earlier in the stream than the last one applied to a session never changes it. So a replayed "Waiting" notification or a late Stop can't flip a newer turn to `waiting`, which would let Radar type mid-turn. Bootstrap snapshots carry the stream position they were read at, and a snapshot only changes a session if it's strictly newer than the last live event at that position. So a re-read "Waiting" notification can never undo a turn that started at the same position.
- **Context.** Later events fill in context the session lacked, such as a surface that was `null`. They never blank out known context, and never move a live session to a different surface or workspace: typing into the wrong tab is worse than not typing. A session resumed after it ended (a new prompt) takes the surface and workspace it resumed in.
- **Decisions.**
  - Resolution is keyed by `request_id` alone and closes only the decision holding that id.
  - A bootstrap `feed.list` closes any open decision Feed no longer holds (it was resolved during a resume gap).
  - A parallel tool call (`PreToolUse`, Feed `toolUse`) keeps an open decision open, because the agent is still blocked on it.
  - A re-sent copy of the open decision keeps its arrival time, so the Feed timeout isn't restarted.
  - `UserPromptSubmit`, `Stop` and `SessionEnd` drop any open decision, because its turn is over.
- **Unseen and ended sessions.**
  - A prompt, tool or decision event creates an unseen session.
  - A Stop for an unseen session is ignored (bootstrap discovers existing ones), so a late Stop never makes a ghost card.
  - Only a new prompt revives an ended session.
- **Closed tabs.** cmux 0.64.22 answers `surface.send_text` with "Surface is not a terminal" (`invalid_params`) when the surface id is no longer in its workspace, i.e. the tab was closed (`TerminalController.swift:5466`). A tab can close without Radar seeing `SessionEnd`, so every `system.tree` read (the one that fetches titles) also lists the live surfaces (`surfacesListed`):
  - A session whose surface isn't listed is `ended`, so its card is hidden like any ended session. It is marked as ended by inference (`endedByMissingTab`) and takes the read's stream position.
  - That end is a guess, not the agent's word, so any agent event from after the read (prompt, tool, decision or Stop) brings the session back, in the tab the event came from. A decision never goes unseen because a read missed a tab. A late or replayed event from before the read can't make a ghost card.
  - It keeps its last activity time, because Radar can't tell when the tab closed. A session idle for longer than 10 min disappears on the next tick.
  - Only a successful, complete read counts. A failed call, a window, workspace or pane without its list, a surface without an id, or a tree with no surfaces at all changes nothing. A pane's `surface_ids` are merged in; cmux builds them from the same pane tabs as `surfaces`, so today they add nothing.
  - A session without a surface, or one already ended, is never judged. Neither is a session with an event later in the stream than the read was asked at (the highest `seq` applied then), because its tab may be newer than the tree. A read asked for before a cmux restart or a bootstrap is dropped, because its stream positions belong to another boot or predate sessions Radar has since learnt about.
  - If a reply still meets a closed tab, the notice says so ("That tab is closed. Jump or open cmux to find the session.") instead of cmux's raw error.
- **Typing blocked.** `typingBlocked` makes a card Jump only. It is set when a reply is refused (§4, `reply`) and by an agent event from a different tab than the session's (`claude --resume` elsewhere: the session's tab no longer has the agent). An event from the session's own tab clears it. A refusal doesn't mark a session that was heard from while the check ran. The mark only drives the card; the safety gate is the check before every reply.

Known v1 limits:

- **One open decision per session.** If two subagents ask at once, the newer request replaces the older on the card, and the older can still be answered in the terminal via Jump.
- **A `working` session never ages.** If both Stop and the Waiting notification are missed, it stays working until the next event.
- **Event times are taken as stamped.** A source whose clock runs ahead delays idle, hide and the Feed expiry by the same amount. Ordering is unaffected because it uses `seq`. A fix is to stamp `pendingSince` with Radar's own receive time; this is tracked for the adapter PR.
- **A decision Feed dropped during a resume gap goes back to `working`.** It should instead stay visible as "answer in terminal"; this is tracked for the adapter PR.

### Bootstrap and resume

1. Sessions come from the events cmux still holds, replayed on subscribe (step 4). For each session Radar sees, `claude-hook-sessions.json` gives its transcript, which gives its last messages (the text resolver). The file only maps sessions to transcripts: a session it lists but the stream doesn't is never shown.
2. `feed.list` → any decisions still pending.
3. `system.tree` → tab titles (see §2; `notification.list` only titles workspaces with a notification).
4. Subscribe to events from the persisted `seq` (`~/Library/Application Support/cmux-radar/events.seq`), which is stored with the `boot_id` it belongs to.
5. If `ack.resume.gap` is true, redo steps 1–3 for every live session, then continue. If the ack's `boot_id` differs from the persisted one, cmux restarted: its `seq` started again at 1, and its `gap` flag only compares the requested `seq` with the new process's range, so it can miss the restart. Start from an empty state and redo steps 1–3, because `seq`s from two boots don't compare.
6. Persist `seq` and `boot_id` only after the event has been reduced.

## 4. Actions

| Action | Allowed when | Implementation |
|---|---|---|
| `reply(text)` | `waiting` or `idle`, `surfaceID != nil`, not `typingBlocked`, and the agent is confirmed in the foreground of that tab | Re-check state right before sending. `surface.send_text` then `surface.send_key enter`. Never sends while `working` (the text would land mid-turn). Never types unless the agent check passes (below), and checks again before Enter. |
| `allow(.once / .always)`, `deny` | `needsPermission`, pending not expired | `feed.permission.reply { request_id, mode }`. cmux takes no deny message, so `RadarAction.deny`'s `message` is dropped until it does. |
| `answer(choices)` | `needsAnswer` | `feed.question.reply { request_id, selections }`. `selections` holds one string per question, in order: the chosen options' **labels**, not their ids, joined with `", "` for a multi-select question. cmux writes them into Claude's AskUserQuestion answers by position (`claudeAskUserQuestionInput` in the CLI); its Feed panel and TUI send the same. Option ids are cmux's (`opt0`, `opt1`… per question), so they repeat across questions. `SessionAction.answer(choices:)` therefore carries one list of option ids per question, by position, and Radar sends nothing when a choice is empty or names an option its question doesn't list. |
| `approvePlan(mode)` / `rejectPlan(feedback)` | `needsPlanApproval` | `feed.exit_plan.reply { request_id, mode, feedback? }`; reject is mode `deny` |
| `jump()` | always | `feed.jump { workstream_id }` (the session id), else focus the surface |

Parameters verified against cmux source (0.64.22).

**The agent must be in front of the tab before Radar types.** A reply (typed text or a numbered chip) lands in the tab. If the agent has exited, been suspended, or left that tab, the tab may be at a shell prompt and the text would run as a command. So, right before typing, Radar reads the session's record from `~/.cmuxterm/claude-hook-sessions.json` and the recorded process from the kernel (`proc_pidinfo` `PROC_PIDTBSDINFO`), and types only when all of these hold:

- The record exists and is in range (a Claude session whose `pid`, `pidStartSeconds` and `pidStartMicroseconds` cmux recorded), checked the way cmux checks it before restoring a session (`RestorableAgentSession.swift:1179-1195`).
- The record's `surfaceId` is the tab Radar types into, compared case-insensitively. cmux rewrites the record on every hook (`CLI/cmux.swift:1086-1108`), so after `claude --resume` in another tab it names that tab.
- A process with that pid is running, is not a zombie, and started at exactly the recorded time, so a reused pid doesn't count. This is cmux's own process identity (`AgentPIDProcessIdentity.swift:14`, `CLI/cmux.swift:1149`).
- It isn't stopped (`SSTOP`, e.g. Ctrl-Z), and its process group is the foreground group of its controlling terminal (`pbi_pgid == e_tpgid`, with a terminal). So a suspended agent, or another program in front of it, refuses.

It fails closed: anything unknown sends nothing. The notice names what was found: the agent has exited, is suspended, isn't in the foreground, now runs in another tab, or can't be confirmed (no record, which includes any non-Claude session). The session is marked `typingBlocked`, so its card offers Jump only. The same check runs again right before `surface.send_key enter`; if it fails, Radar leaves the typed text unsent and says so. Feed answers don't type into the tab and aren't checked. Not covered: a terminal multiplexer such as tmux inside a cmux tab, whose own panes cmux can't see.

### Suggested replies (v1, no LLM)

Chips type a number and Enter into a terminal, so a false positive is a safety issue and the rule is strict. Offer each item of the last numbered list (`1. …` / `2. …`) as a chip that sends its number when either:

- the list ends the message, or
- at most two lines of prose follow it, and one of them asks a question (ends in `?`), such as "Which do you prefer?".

Blank lines and decoration lines (below) don't count. A fence, or any line inside a code block, from the list down rules chips out: a numbered list of program output is not a menu. More than two lines of prose, or prose that asks nothing ("Tests pass."), means the reply moved on. Two, because a closing remark and a question is the longest close seen in practice, and agents write a paragraph per line. The list itself is numbered from 1 without gaps and has at least two items; items may carry indented detail. Otherwise offer nothing; no made-up suggestions.

A list of steps already taken under a yes/no question ("1. Renamed the handler 2. Moved validation. Shall I commit?") still offers chips. Telling a report from a menu would mean reading the words, and the rule stays language-agnostic. So chips inferred from a list under a closing question are **click only**: ⌘1–9 never sends them, because a shortcut fires without the label being read. The options of an open question decision, and a list that ends the message, keep their ⌘1–9 shortcuts. The arming and move guards apply to every chip.

### Card summaries (v1, no LLM)

A card shows the end of the agent's last message, collapsed to two lines, because agents put the ask, the options and the result at the end of a reply. The summary is the last line ending in `?` within the final three paragraphs (so a sign-off under a question, or options under it, don't hide it), else the last paragraph. Headings never count as the question: "Why did the build fail?" as a heading titles an answer. Before choosing it, Radar strips:

- decoration lines: a rule of three or more rule characters (box drawing, em and en dashes, `-`, `=`, `_`, `*`, `~`), alone, spaced (`* * *`) or beside a label of at most four words (`━━━ Results ━━━`, `=== Step 2 of 5 ===`);
- markdown syntax, only where unambiguous: heading markers (a heading stands as its own paragraph), `*`/`_` emphasis that pairs up around text, link syntax down to its text, inline code ticks (the code is kept as written). Strikethrough markers stay, and unpaired markers (`__init__.py`, `src/**/*.ts`, `2 ** 10`) are left as written;
- code blocks, which never become the summary.

Clicking the summary expands the whole message: prose stripped the same way, code blocks as written in monospace, in an area capped at 200 pt that opens at its end. Expansion is per card, keyed by card id, and starts collapsed when the popover opens. A reply that is only its summary has nothing to expand. Expanding or collapsing moves the controls of that card and every card below it, so it counts as a move: they stay inert for the settle window (`armingDelay`).

The summary, the expanded detail and the chips are derived once per reply (cached by the reply text), never per render.

An optional summary-line setting (`defaults write RadarApp summaryLine -string '<pattern>'`, empty by default) is a regular expression, run one line at a time from the end of the message, over its last 4 KB and on lines up to 512 bytes. The last line that matches it, with the match removed, is the summary instead. An invalid pattern never crashes: Radar logs a notice without the pattern and uses the built-in rule. The rule is generic: nothing in it knows a particular prompt framework or marker.

### 4.1 Summaries via `claude -p` (M4)

No API key. Radar shells out to the `claude` CLI the user already has logged in:

```sh
claude -p --model haiku \
  --setting-sources "" \
  --tools "" \
  --no-session-persistence \
  --output-format json \
  "<prompt + last agent message>"
```

| Flag | Why |
|---|---|
| `--setting-sources ""` | Don't load user/project/local settings, so the user's own hooks don't fire for every summary. |
| `--tools ""` | Summarising needs no tools; removes any chance of side effects. |
| `--no-session-persistence` | Don't litter `~/.claude/projects` with one-off sessions. |
| `--output-format json` | Parse `.result`; log `.total_cost_usd` and `.duration_ms`. |
| `--model haiku` | Cheap and fast; configurable. |

Not `--bare`: it skips hooks too, but it only accepts `ANTHROPIC_API_KEY` auth (no OAuth or keychain), which defeats the point.

Run it from the app process, not from inside a cmux terminal. That way cmux's wrapper shim (which injects cmux's own hooks) isn't on `PATH`, and the summariser never shows up as a session in Radar.

Measured on Claude Code 2.1.321: ~1 s and ~$0.0006 per summary with Haiku. A test run with these flags produced no cmux events or Feed entries.

Rules:
- Trigger once per `Stop`, debounced, never while the popover is merely open.
- Cache by `(session_id, hash(last message))`.
- Concurrency limit 2; a 20 s timeout; on failure keep the built-in summary (above).
- Respects the user's plan quota; a settings toggle turns it off entirely.

## 5. Architecture

```
RadarCore (SwiftPM library, no UI, no I/O, fully unit-tested)
  Reducer           pure (RadarState, RadarEvent) -> RadarState
  Actions           reply / allow / deny / answer / plan / jump, and isAllowed
  SuggestedReplies  chips from the agent's own numbered list
  CardSummary       the card summary and the readable reply

RadarCmux (SwiftPM library; pure except one file)
  FrameDecoder, FeedItems   cmux frames and Feed items -> RadarEvents and decisions
  Request, Reply, Coordination   socket calls for actions, Feed lookups, resume rules
  HookSessions, Transcript, TabTitles, TextResolution   the text resolver: transcript paths,
                    last messages, tab titles, and when to read them
  CmuxSocket        the only I/O: Unix-socket calls + reconnecting, resuming event stream

RadarUI (SwiftPM library)
  ReplyField, PermissionBar, QuestionOptions, StatusToken, SessionCardModel

Skins (SwiftPM library)
  ClassicSkin, RadarSkin

RadarApp (SwiftPM executable, MenuBarExtra, accessory activation policy; an app bundle comes later)
  RadarStore        @Observable; drives the reducer from the stream, sends actions (seq not yet persisted)
  CardMapping       sessions -> RadarUI cards, card taps -> actions
  CmuxStateReader   the file I/O: claude-hook-sessions.json and transcript tails (never whole files)
  Hotkeys           (planned) ⌘1–9 answer · ⇥ next session · ⌥⏎ jump · ⌥Space inbox
```

Transcripts grow to many megabytes, so `CmuxStateReader` reads only a file's tail, never the whole file. `workstream.jsonl` (74 MB on the dev machine) isn't read.

### Skin contract

```swift
protocol Skin {
    static var id: String { get }
    static var displayName: String { get }
    associatedtype Popover: View
    @ViewBuilder func popover(sessions: [SessionCardModel], actions: SessionActions) -> Popover
    func menuBarIcon(summary: StatusSummary) -> MenuBarIcon
}
```

Rules: skins receive view models and an `actions` handle only. They can't touch the socket, files or hotkeys. Shared components (`ReplyField`, `PermissionBar`) take a style, so skins restyle rather than rebuild them.

## 6. Privacy

- Everything is local. No network calls in v1.
- cmux marks its event stream as local-sensitive. Radar never forwards it.
- M4 summaries are opt-in and run through the user's existing `claude` CLI login (see §4.1), so there's no API key to manage. Only the last agent message is sent, never tool inputs.

## 7. Testing

Swift Testing, one behaviour per test, nested `@Suite`s per feature and scenario.

- **Reducer:** a test per transition row and edge rule in §3, with property tests over every state. Recorded, scrubbed event fixtures arrive with the cmux adapters that decode them.
- **Bootstrap:** gap handling, persisted `seq`, a missing `claude-hook-sessions.json`.
- **Actions:** reply refused while `working`; reply refused with `surfaceID == nil`; expired pending → jump only.
- **CmuxStateReader:** tail reads (the line and character a read cuts through are dropped); malformed transcript lines skipped.
- **Skins:** snapshot per skin × state (waiting, permission, question, working, idle, empty, 12+ sessions).
- **Contract smoke test** (manual/CI-optional): run against a live cmux and assert the socket methods in §2 exist via `cmux capabilities`.

## 8. Milestones

| | Deliverable | Done when |
|---|---|---|
| M0 | SwiftPM skeleton, CI (build + test), SwiftLint | `swift test` green in CI |
| M1 | `RadarCore`: socket client, reducer, bootstrap, state reader | Reducer suite green; CLI debug dump prints live sessions |
| M2 | Menu bar app + Classic skin + actions | Can answer a real permission prompt and send a text reply from the popover |
| M3 | `⌥Space` inbox + Radar skin + skin switcher | Both skins pass snapshot suite |
| M4 | Opt-in summaries via `claude -p` (§4.1), settings, launch at login | Summary appears within ~2 s of `Stop`; summariser never appears as a session |
| M5 | cmux sidebar extension (CmuxExtensionKit) | |
| v1.0 | Signed + notarised build, Homebrew cask | |

## 9. Risks

| Risk | Mitigation |
|---|---|
| `~/.cmuxterm/*` formats are internal and may change | Isolate behind `CmuxStateReader`; check the cmux version at startup; degrade to socket-only (state without text) instead of crashing. Ask cmux upstream for a `feed.get` with payload. |
| `send_text` racing an agent that just started a turn | Re-check state immediately before sending; disable the reply box while `working`. |
| `surface_id` is sometimes `null` on hook events | Resolve it from `claude-hook-sessions.json` `activeSessionsBySurface`; otherwise jump only. |
| Feed's 120 s timeout | Show a countdown on decision cards; after expiry, offer Jump. |
| `claude` CLI flags change, or `claude` isn't on the app's `PATH` (GUI apps get a minimal `PATH`) | Resolve the binary via a login shell (`zsh -lc 'command -v claude'`) once and cache it; feature-detect flags with `claude --help`; fall back to heuristic summaries. |
| Socket access. cmux's default `automation.socketControlMode` is `cmuxOnly`, which only accepts processes started inside a cmux terminal (an ancestry check), so a menu bar app is refused. | Onboarding asks the user to pick **Automation mode** (same-user local clients, no ancestry check) or **Password mode** in cmux settings; the app detects the refusal and shows that instruction. Never edit the user's cmux settings for them. |
| Socket auth (`CMUX_SOCKET_PASSWORD`) | Read the same sources the cmux CLI does; show a clear settings error. |
| Remote-tmux workspaces: cmux lists the remote panes' ids in `system.tree` instead of the container's (RemoteTmuxControlTopology.swift:331-350). Unverified: whether hooks there report the container id as `surface_id`. If they do, each tree read ends that session and its next event brings it back. | Check against a real remote-tmux surface before relying on closed-tab hiding there. |

## 10. Open questions

1. ~~Exact params for the feed replies.~~ Resolved: see §2.
2. ~~Does `feed.list` return the item payload?~~ Resolved: yes, see §2. The last reply text comes from the agent's transcript (§2), so `workstream.jsonl` isn't needed.
3. Can the menu bar app run unsandboxed (needed for the Unix socket and `~/.cmuxterm`)? Mac App Store distribution would then be out; Homebrew + notarised DMG only.
4. Should Radar also offer itself as a cmux Dock control (`dock.json`) for users who don't want a menu bar icon?
5. ~~Are Feed `request_id`s unique across sessions?~~ Resolved: yes, they embed the session id and a timestamp.
6. ~~Which events mark a permission or question as decided or expired?~~ Resolved from the cmux 0.64.22 source:
   - A decision arrives as `agent.hook.PermissionRequest`, `agent.hook.AskUserQuestion` or `agent.hook.ExitPlanMode`. cmux's CLI renames Claude's `PermissionRequest` for the AskUserQuestion and ExitPlanMode tools to the tool's name (`FeedEventClassifier.dedicatedApprovalEvent`), and Feed holds all three (`FeedCoordinator.isBlockingDecisionEvent`).
   - Every hook phase is published twice, as `agent.hook.<HookEventName>` and `feed.item.<phase>`, with the same payload (`CmuxEventBus.publishWorkstreamEvent`). `received` is published when Feed accepts the hook.
   - `completed` follows when the user decides or when Feed stops waiting after 120 s. `payload.result.status` says which: `resolved` (with the `decision`) or `timed_out` (`TerminalController+FeedAcknowledgment.swift`, `FeedSocketEncoding.payload`). A timed-out item turns `expired` in `feed.list`, and the agent falls back to its own terminal prompt. Telemetry hooks complete at once with `acknowledged`.
   - `feed.item.resolved` is published only after a successful socket reply (`feed.permission.reply`, `feed.question.reply`, `feed.exit_plan.reply`), with the request id at `payload.params.request_id` (`CmuxSocketEventMapper.publishResult`). Clicks in cmux's own Feed panel don't produce it, and cmux answers `delivered: true` even when Feed had already stopped waiting, so `feed.item.completed` is the signal to rely on.
   - Still worth a live capture: committing scrubbed real frames as golden test fixtures. The mapping no longer depends on one.

## Design references

Mockups for Classic, Inbox, Sidebar, icon states, and the Radar, Groovebox, Departures and Flyer skins are in [`docs/design/mockups/`](design/mockups/README.md).
