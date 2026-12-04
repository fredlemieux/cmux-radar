# cmux-radar

> See every AI coding agent running in [cmux](https://cmux.com) from your menu bar: which ones are working, which are waiting on you, and what they're asking. Answer without switching tabs.

**Status:** pre-alpha. A first menu bar app runs against a live cmux; see [What works today](#what-works-today).

---

## Why

cmux's notification menu tells you *that* an agent is waiting ("Claude is waiting for your input") but not *what* it wants. With six tabs open you end up clicking through each one to find out.

cmux-radar shows every agent session as a card with:

- **Status**: working, waiting on you, asking permission, idle
- **What happened**: a short summary of the last turn
- **The pending question**, in full, with one-tap suggested replies
- **A reply box** that types your answer straight into that agent's cmux tab, so you don't have to switch to it
- **Allow / Always / Deny** for permission prompts, inline

## Surfaces

| Surface | Trigger | Purpose |
|---|---|---|
| **Menu bar popover** | click the icon | Glanceable card stack. Answer the common case in one click. |
| **Inbox panel** | `⌥Space` | Keyboard-first, two-pane: sessions on the left, full context and reply on the right. |
| **cmux sidebar** | cmux right sidebar tab | Same cards inside cmux, built on cmux's sidebar extension support. |

## Skins

The presentation layer is swappable. All skins share the same data, keyboard shortcuts and reply behaviour. A skin only decides how things look.

| Skin | Status | Feel |
|---|---|---|
| **Classic** | v1 (default) | Calm, functional card stack |
| **Radar** | v1 | Phosphor scope. Sessions are blips; waiting ones flash amber; reply via a teletype panel |
| Groovebox | open for contribution | Sessions as lit sampler pads |
| Departures | open for contribution | Split-flap board; questions arrive as boarding passes |
| Flyer | open for contribution | Acid rave flyer; sessions as the lineup, answers as tear-off tabs |

Mockups for every skin and surface: [docs/design/mockups](docs/design/mockups/README.md).

## Architecture

```
cmux  ──  events.stream · feed.list · feed.*.reply · system.tree · surface.send_text / send_key / focus
      ──  ~/.cmuxterm/claude-hook-sessions.json → the agent's transcript (tail reads only)
  │
RadarCmux            the cmux adapter: decodes frames, Feed items, tab titles and transcripts
  └─ CmuxClient      the one I/O file: Unix-socket calls + reconnecting event stream
  │
RadarCore            pure domain logic, no UI, no I/O
  ├─ Reducer         (state, event) -> state; sessions, statuses, open decisions
  ├─ Actions         reply · allow · deny · answer · approve / reject plan · jump, and when each is allowed
  ├─ SuggestedReplies chips from the agent's own numbered list
  └─ CardSummary     a card's summary (the reply's last paragraph) and the readable reply
  │
RadarUI              presentational SwiftUI: cards, popovers, skins (Classic, Radar)
  │
RadarApp             menu bar app: RadarStore binds the reducer, the client and the Classic popover
  └─ CmuxStateReader the file I/O: cmux's hook state file and transcript tails
```

Planned, not built yet: summaries, hotkeys and the inbox panel.

### Design rules

1. **cmux is the source of truth.** Radar reads cmux's own events and notifications and doesn't install any hooks of its own. If cmux knows an agent is waiting, Radar knows too.
2. **Skins only draw.** Shortcuts, replies and permission decisions live in `RadarCore`, so a skin can't break answering.
3. **Replies go only to idle or waiting sessions, and only to a live agent.** The reply box is disabled while an agent is mid-turn, so text never lands in the middle of one. Right before typing, and again before Enter, Radar confirms that the agent cmux recorded is running in that tab and owns its terminal, so text never lands at a shell prompt.
4. **Local only.** Nothing leaves the machine except optional summaries, which are opt-in and use your own API key.

## Requirements

- macOS 14 or later
- Swift 6.2 or later: Xcode 26 or later, or the Command Line Tools (`xcode-select --install`)
- cmux 0.64.22 or later (the socket contract was verified against 0.64.22), with agent hooks enabled (`cmux hooks setup`)

## Run it

```sh
make run          # or: swift run RadarApp
```

The app lives in the menu bar only (no Dock icon, no window). Click the radar icon to open the popover; **Quit** is at the bottom of it. There is no app bundle yet, so it runs from the build directory and stops when you quit it.

### One-time cmux setting: Automation mode

cmux's default socket mode only accepts commands from processes started inside its own terminals. Radar runs on its own, so cmux refuses it until you allow local automation clients:

1. In cmux, open **Settings** (⌘,) and go to **Automation**.
2. Set **Socket Control Mode** to **Automation mode** ("Allow external local automation clients from this macOS user").

cmux applies the change straight away and Radar retries every few seconds, so there's no need to restart either app. Radar never changes cmux's settings itself. Password mode isn't supported yet: Radar shows the same refusal and instructions.

### What works today

| Works | Notes |
|---|---|
| Live session list | Read from cmux's event stream. On launch Radar replays the events cmux still holds, so recently active sessions show up straight away. Statuses: working, waiting, idle; ended sessions are hidden. |
| Names and text | Each card is named after its cmux tab and summarises the agent's last reply, read from the session's transcript when it appears and after each turn. The summary is the reply's last paragraph, where the ask or the result usually is (see [Card summaries](#card-summaries)); click it to read the whole reply. A numbered list that ends a reply, or sits under a closing question, offers its items as chips. Chips from a list under a closing question are click only: ⌘1–9 doesn't send them. |
| Permission requests | Allow (once), Always and Deny, sent through cmux Feed, with a countdown until Feed stops waiting. |
| Questions | A single question shows its options as chips; picking one answers it. A decision with several questions is answered in the terminal (Jump). |
| Plans | Allow or Always approves the plan (cmux's `manual` mode, so edits still ask); Deny rejects it. |
| Replies | Typed into the session's terminal tab, only while the session is waiting, has a tab to type into, and its agent is confirmed in the foreground of that tab. Anything Radar can't confirm is refused, with Jump offered instead. |
| Jump | Focuses the session's tab in cmux. |
| Connection states | Clear instructions when cmux refuses Radar or isn't running; reconnects and resumes on its own. |

Answering (permissions, questions, plans, replies, jump) follows cmux's socket contract and is covered by unit tests, but hasn't been exercised against a live agent yet.

Not yet:

- Text for agents other than Claude Code: only Claude's hook state file is read.
- Typing into agents other than Claude Code. Radar confirms the agent from Claude's hook state file, so a Codex or other session can't be confirmed and its replies are refused (fail closed). Answer those in the tab (Jump).
- Answering a question by typing free text, picking several options, or answering several questions from the card (jump to the tab instead).
- Remembering the stream position between launches; each launch starts from what cmux still holds.
- Password mode, the `⌥Space` inbox, the Radar skin, global hotkeys, an app bundle and launch at login.

### Card summaries

A card summarises the end of the agent's reply in two lines: the last question in its final three paragraphs (the ask), or else the last paragraph (the result). Decoration is left out first: rule lines (`---`, `━━━━`), a rule beside a short label such as `━━━ Results ━━━` or `=== Step 2 of 5 ===`, markdown syntax where it is unambiguous (headings, paired emphasis, link targets, code ticks) and code blocks. Strikethrough stays, so struck-out text never reads as live, and paths such as `__init__.py` or `src/**/*.ts` are left as written. Click the summary to expand the whole reply, with code blocks shown in monospace; it scrolls once it is taller than 200 pt and opens at its end. Each card starts collapsed when the popover opens. Expanding or collapsing moves the controls below it, so they stay inert for a moment, as after any other move.

If your agent writes a summary line of its own, Radar can use it instead. Set a pattern (a regular expression; plain text such as `TL;DR:` matches itself) and restart Radar:

```sh
defaults write RadarApp summaryLine -string 'TL;DR:'
```

The pattern runs one line at a time, from the end of the reply, over its last 4 KB only and on lines up to 512 bytes, once per reply. The last line that matches becomes the summary, with the matched text removed. Keep it simple and anchored (`^TL;DR:`): it is a backtracking regular expression. A reply with no matching line falls back to the built-in summary. An invalid pattern is ignored (Radar logs a notice and uses the built-in summary). `defaults delete RadarApp summaryLine` turns it off.

### Troubleshooting the connection

| Symptom | Fix |
|---|---|
| Warning triangle in the menu bar; the popover says "cmux isn't letting Radar connect" | cmux is in its default socket mode. Switch it to Automation mode (above). Radar connects within a few seconds. |
| The popover says "cmux isn't running" | Start cmux. If it is running, check which socket Radar is using (below). |
| It connected from one terminal but not another | Started from inside a cmux terminal, Radar counts as a cmux process and may be let in without Automation mode. Started anywhere else, it needs Automation mode. |
| Which socket is Radar using? | `CMUX_SOCKET_PATH` if set. Otherwise the first of these that accepts a connection, checked again on every reconnect: `~/.local/state/cmux/cmux.sock`, each path in cmux's `last-socket-path` marker files (`~/.local/state/cmux/`, then the older `~/Library/Application Support/cmux/`, then `/tmp/cmux-last-socket-path`), then `~/.local/state/cmux/cmux-<uid>.sock`. |
| What is Radar seeing? | `log stream --predicate 'subsystem == "cmux-radar"'` prints each connection change, stream problem, cmux restart and failed call. Everything Radar logs is at notice level or above, so no `--level` flag is needed. |

## Development

### Quick start

```sh
make bootstrap   # Homebrew tools (SwiftLint, SwiftFormat, lefthook) + git hooks
make check       # lint + build + test: what CI runs; run before every push
make run         # launch the menu bar app against the running cmux
make catalog     # open the component catalog (the project's Storybook)
make help        # every task
```

Works with full Xcode or just the Command Line Tools (`xcode-select --install`); see [ADR 0001](docs/adr/0001-swiftpm-without-xcode.md).

### Layout

| Path | What |
|---|---|
| `Sources/RadarCore` | Pure domain logic: session model, reducer, actions. No UI, no I/O. |
| `Sources/RadarCmux` | The cmux adapter: decodes frames and Feed items, builds socket calls, and the thin Unix-socket client. |
| `Sources/RadarApp` | The menu bar app: binds the store to the Classic popover (`make run`). |
| `Sources/RadarUI` | Presentational SwiftUI components. Display-ready inputs only. |
| `Sources/RadarCatalog` | Component catalog app: every component, every state, live controls. |
| `Sources/RadarSnapshot` | Snapshot testing without XCTest ([ADR 0002](docs/adr/0002-in-repo-snapshots-and-catalog.md)). |
| `Tests/*` | Swift Testing suites; snapshot references in `__Snapshots__/`. |

### Component catalog

`make catalog` opens **Radar Catalog**, the project's Storybook:

| Area | What it does |
|---|---|
| Sidebar | Components grouped as atoms → molecules → organisms → templates, with story counts and search |
| Playground | Live controls (text, toggles, pickers, sliders) for the component's inputs |
| Stories | Every named state, rendered live and clickable; Dark / Light / Side by side; 1×–2× zoom |
| Actions | Every tap or submit from any story, with the story it came from |

`make catalog COMPONENT=ClassicPopover` opens straight onto a component. The ClassicPopover playground is live: answer a card and it moves on, as the real app will.

Stories live in `Sources/RadarStories`. Adding one gives you a catalog entry **and** a snapshot test in both appearances: run `make test` once to record, review the PNG, run again.

### Quality gates

| Gate | How |
|---|---|
| Strict compiler | Swift 6 mode, warnings are errors, explicit imports |
| Lint + format | SwiftLint `--strict`, SwiftFormat; no force unwraps/casts/tries, no suppressions |
| Tests | Swift Testing, one behaviour per test, named as sentences |
| Property tests | PropertyBased, random seeds, failures print a replayable seed ([ADR 0003](docs/adr/0003-random-property-seeds.md)) |
| Mutation | Muter, ≥ 90% (`make mutate`, `make mutate-changed`) |
| Visual | Snapshot PNGs committed and reviewed; catalog checked before UI PRs |
| Commits | Conventional Commits via lefthook; stacked PRs |

### Troubleshooting

| Symptom | Fix |
|---|---|
| `no such module 'Testing'` or `lib_TestingInterop.dylib` not loaded | Use `make test`, not bare `swift test`; it adds the Command Line Tools paths. |
| SwiftLint: `Loading sourcekitdInProc.framework failed` | Use `make lint` (wraps SwiftLint with the CLT SourceKit path). |
| A snapshot test fails with "Recorded snapshot" | Expected on first run of a new snapshot: review the PNG, re-run. |
| A snapshot differs | Open `<name>.failure.png` next to the reference. If the change is intended: `make snapshots-record`. |
| lefthook says `core.hooksPath is set globally` | `make bootstrap` sets a repo-local hooks path; each hook still runs your global hook of the same name first. |

### Costs

No servers; the app is fully local. The only ongoing cost is the Apple Developer Program ($99/year, for notarised releases); CI is free because the repo is public. Details and forecast: [architecture-and-costs](docs/architecture-and-costs.md).

## Docs

- [Spec](docs/SPEC.md)
- [Engineering standards](docs/standards.md)
- [Architecture and costs](docs/architecture-and-costs.md)
- [ADRs](docs/adr/)

## Roadmap

- [x] `RadarCore`: session model, reducer, action rules, suggested replies
- [x] cmux adapter: event and Feed decoding, socket client, session store
- [x] Classic skin + menu bar app (first cut, `make run`)
- [x] cmux state-file reader (tab titles, last messages, suggested replies)
- [ ] Inbox panel (`⌥Space`)
- [ ] Radar skin
- [ ] cmux sidebar extension
- [ ] Summaries (opt-in)
- [ ] Skin authoring guide + snapshot test harness
- [ ] Homebrew cask

## Contributing a skin

Coming with v1: implement the `Skin` protocol in a single SwiftUI file, add snapshot tests for each session state (waiting, permission, working, idle, empty, many), and open a PR.

## License

MIT
