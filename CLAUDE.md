# Claude Label Bar — working notes

macOS menu-bar app (fork of claude-lights, plan in `docs/fork/PLAN.md`)
showing local Claude Code sessions as status dots, with a notch label strip and
one-click jump to a session's tmux pane and iTerm2/Terminal tab.

**Security invariants (enforced by `scripts/check-no-network.sh`, run by
`bundle.sh`):** no network, no updater (no UpdaterEngine, Sparkle, GitHub
URLs, quarantine/xattr handling, update keys in Info.plist), no
`CLAUDE_LIGHTS_*` env hooks, no `Process(` outside `Shell.swift`. Shell
allows only `ps` and `tmux` (AppleScript runs in-process via `AppleScriptRunner`; `osascript` is banned) (fixed install paths, no login shell).
Do not add a way to turn any of this back on.

**Authoritative design + decisions:** `docs/superpowers/specs/2026-07-07-claude-lights-design.md`.
Read it before changing behavior. Per-fix rationale lives in `git log`.

## Layout
- `Sources/ClaudeLightsCore` — pure, fully unit-tested logic (parsing, state
  mapping, tmux joining, sorting, transitions). No AppKit.
- `Sources/ClaudeLights` — AppKit/SwiftUI shell (poller, tray, notch strip,
  jumper, notifier). Not unit-tested; verify by running.

## Build / test / release
- `swift test` — runs the Core suite (keep it green).
- `scripts/bundle.sh` — runs the no-network check, builds
  `build/ClaudeLabelBar.app` (universal, ad-hoc signed; bundle id
  `local.claudelabelbar.ClaudeLabelBar`, version 0.1.0).
- App icon: edit `assets/icon.svg`, then `scripts/make_icon.sh` regenerates
  `assets/icon-1024.png` and `assets/AppIcon.icns` (bundle.sh copies the .icns).
  Notification banners keep the old icon until every other copy of the bundle id
  (e.g. an old `/Applications/ClaudeLights.app`) is gone and the per-user caches
  are cleared: `rm -rf "$(getconf DARWIN_USER_CACHE_DIR)"com.apple.{iconservices,notificationcenterui}`
  then `killall iconservicesagent usernoted NotificationCenter`.
## Hard-won facts (don't re-derive)
- **Data source is the registry, not the CLI.** Read `~/.claude/sessions/<pid>.json`
  directly (with `kill(pid,0)` liveness); `claude agents --json` is only the
  schema reference. Registry uses `kind:"bg"` (CLI prints `"background"`).
- **Status values:** `busy`/`working`/`running` → working; `shell` → greenBg
  (main thread answered, background task still running — green disc, static
  gear; verified on 2.1.212 that foreground commands report `busy`, though
  2.1.209 reported `shell` for those too); `waiting` (+ `waitingFor` reason)
  → needs-you (red); `idle`/`state:done` → done. Unknown → gray, never
  crash. `waiting` requires Claude Code ≥ 2.1.207. greenBg notifies once on
  busy→shell (the answer), never again on shell→idle.
- **A backgrounded session leaves a stale interactive record + a live bg
  record under one sessionId** — merge by sessionId, freshest wins status.
- **Session title** (`/status`/`/resume`) is persisted as `ai-title` lines in
  the transcript jsonl; transcripts contain binary bytes so `rg` needs `-a`.
  A `/rename` wins over it: the registry's `name` with `nameSource:"user"`
  (also `custom-title` lines). Claude Code keeps appending the *old*
  `ai-title` after a rename, so reading only `ai-title` shows a stale name.
- **tmux from a Finder-launched GUI app:** its `$TMPDIR` differs from the
  terminal's, so locate the server socket explicitly (`Tmux` helper scans
  `TMUX_TMPDIR`/`TMPDIR`/`/tmp`, passes `-S`). And **this tmux sanitizes tabs
  in `-F` output to `_`** — field separator is the printable `|CL|`, not `\t`.
- **Jump:** tmux → `select-window`/`select-pane` + focus the client tab by
  tty (AppleScript). Non-tmux → focus by the session's own tty. Only iTerm2 and
  Apple Terminal are supported. Menu rebuilds on open (NSMenuDelegate) so
  toggle checkmarks are live.
- **Jump glow** (`FocusGlowController` + Core `FocusGlow`): outline around the
  terminal's front window after a jump, from `CGWindowListCopyWindowInfo`
  bounds only (never read window names: that needs Screen Recording). CG
  coords are top-left of the MAIN display; AppKit's are bottom-left of it, so
  `y = mainHeight - cg.maxY` holds on every display. Toggle `focusGlow`.
- **Seen/on-screen** = the session's tmux window is active in the client on
  the *frontmost tab* (frontmost-tty via AppleScript), not just any terminal
  frontmost. Dot order is **stable by launch time**, never by state.
- **Close session** (⌥ turns a tray row into the same details submenu a
  bar dot's right-click shows — `SessionDetailsMenu` — ending in Close;
  both confirm): stops every live pid of the session (bg record too) and
  the process groups of its Bash commands — each tool call leads its own
  group, so neither SIGTERM to claude nor `kill-pane` reaches them;
  collect them *before* claude exits (they re-parent to launchd). Then
  only Claude's own pane: `kill-pane -t %id` / the
  terminal tab with claude's tty (Terminal.app's AppleScript
  can only close windows: closed only when it is the window's sole tab).
  Bar menu summary
  = newest `away_summary` recap, else `last-prompt` (2 MB tail).
- **Never observe the status button's `effectiveAppearance`** (KVO) to
  re-tint the tray icon: setting `button.image` makes AppKit redraw the
  item's per-display copies, which flips that appearance and fires the
  observer again — an endless loop at ~90% CPU. Resolve appearance-dependent
  ink inside the `NSImage` drawing handler (`NSAppearance.currentDrawing()`)
  instead; each menu bar then gets the right ink with no observer.

## Open issue
- App is **ad-hoc signed** (no Team ID). macOS Automation (AppleScript)
  permission is fragile across reboots/rebuilds — jump can silently stop
  focusing tabs until re-granted. Real fix: Developer ID signing + notarize
  (Apple Developer Program). Not done.
