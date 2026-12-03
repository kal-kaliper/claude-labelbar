# Claude Label Bar: fork plan

Fork of `agate/claude-lights` (upstream commit `e0347f5`, v0.9.0, MIT). Branch `labelbar`, remote `upstream`.

## Goal

A thin strip across the top of the screen that shows the label of every running Claude Code session (its `/rename` name, else Claude's AI title, else the project folder). Clicking a label focuses that session: tmux window/pane plus the iTerm2 tab, which claude-lights already does. Nothing else is required.

Target setup: every Claude session runs in its own tmux session (`cc-<dir>[-N]`), each attached from its own iTerm2 tab or window. Sessions are named with `/rename` (e.g. "api", "docs").

## Security review findings (upstream code, read in full for network and process paths)

No third-party package dependencies (`Package.swift` has none). Exactly two network paths exist, both in the auto-updater. No telemetry.

| # | Finding | Severity | Plan |
|---|---|---|---|
| S1 | **Auto-updater replaces the running app with an unsigned zip from the upstream author's GitHub releases** (`GitHubUpdater.swift`, `UpdateInstaller.swift`). Checks on launch and every 24 h; validation is only "bundle id matches", then strips quarantine and relaunches. Anyone controlling the upstream repo or its releases gets arbitrary code on this Mac with the app's AppleScript control of iTerm2 (which can type into every terminal). This is the main exfiltration and supply-chain risk. | High | Delete the updater, its UI, its tests and the `UpdaterEngine` protocol. App then makes zero network calls. |
| S2 | **Auto-save to iCloud Drive is ON by default, every 15 s** (`AppDelegate.autoSaveKey`, `SnapshotStore`). Snapshots include each pane's cwd, Claude session ids, names and the pane's full command line (`SnapshotPane.command`), which can carry tokens passed as arguments. Data goes to the user's own iCloud, not a third party, but leaves the machine silently. | Medium | Remove Save/Restore and auto-save entirely (not needed for the label bar). |
| S3 | Usage meter runs `claude -p` with a `get_usage` control request every 30 min (`UsageMonitor`). Local only, no model call, hooks and MCP disabled; but it spawns the CLI on a timer and resolves the binary through a login shell (`zsh -lc command -v claude`). | Low | Remove the usage meter (not needed). |
| S4 | AppleScript strings interpolate a tty (from `ps`) and tmux session names (shell-quoted in `TmuxMapper.attachCommand`, then AppleScript-escaped). Inputs are local process data; no injection path from outside found. | Low | Keep. Add a unit test that a session name containing `'`, `"` and `\` produces a safely quoted attach command. |
| S5 | `Close` sends SIGTERM/SIGKILL to session pids and closes tabs; behind a confirmation dialog. | Low | Keep, behind its confirmation. |
| S6 | Reads `~/.claude/sessions/*.json` and the tail of transcripts under `~/.claude/projects` (titles, last prompt for the details menu). Read only, stays in-process. | Info | Keep. |

Also: bundle id `me.honghao.ClaudeLights` collides with an upstream install and the updater's validation. Change it.

## Codex review (2026-12-03) and convergence

Codex (gpt-5.6-terra, read-only, high effort) checked the plan against the code. All findings accepted:

- S3 re-rated: the usage probe launches the user's `claude` binary, which may contact Anthropic. Treat it as network-capable external code execution; delete it.
- Missed write paths: `CLAUDE_LIGHTS_DEBUG_LOG` (arbitrary-path append, `AppDelegate.swift:66,286`), `CLAUDE_LIGHTS_DEMO_SNAPSHOT_DIR` (PNG writes, `FloatingBar.swift:310,362`), `ErrorLog` (`~/Library/Logs`). Delete all demo/debug env hooks, `snapshot(to:)`, `debugLogHitTest`, `debugSyntheticClick`, `openMenu()`, `ErrorLog.swift`.
- Notifications copy titles and transcript excerpts to Notification Center. Decision: keep notifications, but the body carries only the session label and its state; no transcript text.
- `scripts/demo/` launches Chrome to an external site and loads remote fonts. Delete `scripts/demo/` and `site/` (and `scripts/gen_site_art.py`).
- Deletion list made explicit (below), including `Tmux.serverEnvironment`, `UsageMeterIcon`, the Poller's `UsageProbe` filter, snapshot/usage wiring in `AppDelegate` and `StatusItemController`.
- Reduce launch surface rather than allowlist it: remove herdr support, VS Code jumping, and "open a new terminal window" (the target setup is tmux in Terminal or iTerm2). Keep Close behind its confirmation. Remove the login-shell fallback in `BinaryLocator` (it runs shell startup files); probe fixed paths only.
- The guard must be enforced in code: one launcher with a typed allowlist, plus the grep tripwire.
- `TmuxMapper.attachCommand` interpolates `tmuxPath` unquoted; becomes moot once new-window creation is removed (delete the function and its test).
- Label precedence confirmed: nonblank `/rename` with `nameSource == "user"` > AI transcript title > project dir (`Session.swift:155,174`, tested at `SessionBuilderTests.swift:118`).
- Panel pitfalls: a full-width transparent panel would swallow clicks; right-click currently depends on hover state; "focused screen" means the screen under the pointer; `isOnScreen` lags up to one poll. All addressed in WP2.
- Login item already exists (`StatusItemController.swift:233,404`); keep it, opt-in.

## Work packages

### WP1: hardening (first)

Delete:
1. Updater: `GitHubUpdater.swift`, `UpdateInstaller.swift`, `ClaudeLightsCore/UpdateCheck.swift`, `UpdateCheckTests`, the `UpdaterEngine` protocol, all updater menu items, delegate methods and `CLAUDE_LIGHTS_DEMO_AUTOINSTALL`.
2. Save/Restore/auto-save: `SnapshotStore`, `SnapshotService`, `SnapshotBuilder`, `SnapshotCodec`, `Snapshot`, `SnapshotMenu`, `RestorePlan`, `AutoSaveTracker`; tests `AutoSaveTrackerTests`, `RestorePlanTests`, `SnapshotBuilderTests`, `SnapshotCodecTests`, `SnapshotMenuTests`; snapshot fields/setup/helpers in `AppDelegate` and menu items/selectors/`addSnapshotEntries` in `StatusItemController`; `Tmux.serverEnvironment`. Keep `ProcessTable` (+ tests; drop only a test that exists solely for snapshots).
3. Usage meter: `UsageMonitor`, `UsageMenuView`, `ClaudeLightsCore/Usage.swift`, `UsageTests`, `UsageMeterIcon` in `StatusIcon.swift`, the Poller's `UsageProbe` filter, usage UI in `StatusItemController`.
4. Debug/demo hooks: every `CLAUDE_LIGHTS_*` env var in `Sources/`, `snapshot(to:)`, `debugLogHitTest`, `debugSyntheticClick`, `openMenu()`, `ErrorLog.swift`; delete `scripts/demo/`, `site/`, `scripts/gen_site_art.py`.
5. herdr (`Herdr.swift`, `HerdrMapper`, tests, all call sites), VS Code jump, terminal-window creation (`openTerminalWindow`, `offerToOpenWindow`, `TmuxMapper.attachCommand` + its test). Apple Terminal focus may stay (AppleScript only).
6. `BinaryLocator`: fixed candidate paths only, no `zsh -lc`.
7. Notifications: body = label + state only; no transcript excerpts. Drop transcript reads that only fed notifications (keep those that feed titles and the details menu).

Add:
8. `Shell` becomes the only `Process` user, taking `enum Executable { case ps, osascript, tmux(path) }` (tmux path from fixed candidates). No other `Process(` in `Sources/`.
9. `scripts/check-no-network.sh`: fails if `Sources/` contains `URLSession`, `URLRequest`, `import Network`, `CFNetwork`, `NWConnection`, `NSURLConnection`, `WKWebView`, `dlopen`, `NSWorkspace.shared.open`, `CLAUDE_LIGHTS_`, or `Process(` outside `Shell.swift`. `bundle.sh` runs it before `swift build`.
10. Bundle id `local.claudelabelbar.ClaudeLabelBar`, name "Claude Label Bar", version `0.1.0`.
11. `swift test` green; `bundle.sh` builds.

### WP2: notch label strip (after WP1)

Requirement: the strip must be visible without clicking, and easy to bring up at any moment. Use the notch.

Geometry (built-in display, measured 2026-12-03): frame 1800x1169 pt, `safeAreaInsets.top` 38, notch between `auxiliaryTopLeftArea.maxX` (790) and `auxiliaryTopRightArea.minX` (1010). Compute from `NSScreen` at runtime, never hard-code.

Window: borderless non-activating `NSPanel`, level above the menu bar (`.mainMenu + 3`, as notch apps do), `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`, `hidesOnDeactivate = false`, black background with continuous-corner bottom radius so it reads as part of the notch. Never takes key focus. Hit-testing returns nil outside the drawn shape so clicks fall through.

States:
- **Collapsed (always on):** a black shape exactly over the notch, widened by a right ear only (never on the left), sized to its content: count of sessions waiting on you (red) and working (amber) side by side; with both zero there is no ear, just the notch-sized shape. Zero clicks to see whether anything needs you.
- **Expanded (hover, no click):** pointer enters the notch region (notch rect + right ear, plus the top 4 pt of the screen across the notch's width) → after 50 ms the shape grows (100 ms ease-out, the pills fading in from the start) downward and sideways into a strip under the menu bar showing every session as a pill: leading status dot (existing colour + glyph encoding), label text, highlight on the session whose tmux pane is focused in the frontmost terminal (sampled each poll; may lag up to one poll). Pill text is never truncated, shrunk or scrolled. A label wraps inside its pill when it alone is wider than the available width, and `LabelLayout` (Core, unit tested) flows the pills into as many rows as needed, centred on the notch, within the screen width minus margins. The label is the `/rename` name, else the project directory name; the AI title never appears on a pill (it is in the tooltip). Every size (font, pill height, dot, padding, spacing, tooltip font and wrap width, ears) derives from one `StripScale` preset (Small x0.8, Medium, Large x1.2; Medium is the reference), chosen in the tray menu under "Strip size" and persisted. The expanded shape is the notch column flowing into one fully rounded rectangle (top and bottom corners alike). While expanded, the keep-open zone is the strip's full width from the very top of the screen down to the strip's bottom (`StripGeometry.keepOpenZone`; hover tracking only, so the menu-bar band still takes clicks); it hides immediately (no delay, no animation) when the pointer leaves that zone.
- **Pinned:** a global hotkey (default ⌃⌥Space, Carbon `RegisterEventHotKey`, no Accessibility permission needed) toggles pinned-expanded; a tray menu item does the same. Option "Always expanded" in the tray menu.

Pill colours ("tinted glass", option F in `docs/fork/palettes.html`): each pill is a translucent tint of one of 10 hues (HSL degrees 200, 265, 10, 150, 38, 320, 220, 175, 25, 240; `PillPalette`, Core) over the black strip: fill hsla(h,60%,55%) at 16% opacity (26% on hover, no gradient), 1 pt inside border hsla(h,60%,65%) at 35%, opaque text hsl(h,45%,85%). The hue is a stable FNV-1a hash of the strip label; on a collision the later session (launch order) takes the next free hue, sessions sharing a label share a hue, and more than 10 distinct labels repeat hues. A never-renamed pill (project-dir label) is the same at 60% opacity overall. The 12 pt status dot keeps its colour and glyph; the focused session has a 2 pt white outline outside the tinted border; the tooltip title starts with a swatch in the pill's text colour. Tests check the text against the effective fill (fill over black) at >= 4.5:1.

Interaction: left-click a pill jumps (existing `Jumper`, tmux + iTerm2 tab). Right-click resolves the session from the clicked pill (not `hoveredId`) and opens `SessionDetailsMenu`. Hover over a pill shows a tooltip (font and wrap width from `StripScale`, clamped to the screen's visible frame): the AI title and one-line summary, then, when "Show transcript preview on hover" is on (tray toggle, default on, UserDefaults `transcriptPreview`): the `waitingFor` reason for a red session, then Claude's own recent text only (no prompt, no prefix): assistant `text` blocks collected backwards from the end of the transcript, current turn first and then the previous turn, shown chronologically (newest at the bottom) and capped at 8 visual lines at the tooltip wrap width. When the text is longer, the oldest part is cut and the "…" goes at the top. Truncation with "…" is allowed only here, never on pills. The transcript tail (256 KB, growing to at most 2 MB) is read on a background queue only when the tooltip opens, parsed leniently line by line by `TranscriptPreviewParser` (Core, unit tested; skips tool_use/tool_result/thinking blocks, sidechain and API-error records, and uses meta, slash-command, hook and interrupted records only as non-prompts when finding turn boundaries; strips ANSI and light markdown), and nothing is cached or polled after the tooltip closes.

Screens: the strip lives on the screen under the pointer (existing policy, stated explicitly). On a screen without a notch (external display), the collapsed state is a centred black tab under/over the menu bar at the same height with the same right ear and hover/expand behaviour.

Jump glow: after a successful jump (focus script answered ok, or a new window opened; never for activate-only fallbacks) a click-through `.floating` panel draws a 3 pt rounded outline plus a ~10 pt blur around the terminal's frontmost layer-0 window, in the session's pill hue at hsl(h,70%,65%) (`FocusGlow`, Core, unit tested: CG-to-AppKit conversion anchored on the main display's height, outset, stability, colour). Bounds come from `CGWindowListCopyWindowInfo` (`kCGWindowBounds` only: no window names, no Screen Recording permission), polled every 30 ms up to 400 ms until two reads agree (if still moving at 400 ms the last bounds are used; if no window is found, nothing shows). Shown instantly, held 350 ms, faded over 800 ms; a new jump replaces it. Reduce Motion: no fade, hidden after 900 ms. Tray toggle "Highlight window after jump", default on, UserDefaults `focusGlow`. Known limit: when the target window is on another Space the poll may first see the terminal's top window on the current Space.

Fullscreen: the strip shows over fullscreen apps (notch apps behave this way). Accept it covers the top edge there while expanded.

Order stable by launch time. Keep the dot `FloatingBar` code path deletable: replace it (no dots mode) to keep the codebase small. Remove drag, pinning-to-corner and fraction persistence code.

Tray menu keeps: session list with jump, Show strip, Always expanded, Show transcript preview on hover, Strip size, hotkey shown as text, Launch at login, Quit.

### WP3: verification (Claude, after WP2)

`swift test`; `check-no-network.sh`; build; launch; confirm each running session's label matches its tmux pane title; hover the notch expands without a click; ⌃⌥Space pins; clicking each pill focuses the right iTerm2 tab; `lsof -i -a -p <pid>` shows no sockets; manual checks on: fullscreen app, external display, Spaces switch, display unplug.

## Out of scope

Pushing to GitHub, notarization, upstream PRs.
