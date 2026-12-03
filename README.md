# Claude Label Bar

A macOS app that turns the MacBook notch into a switcher for your Claude Code
sessions. Point at the notch and a strip drops down with one pill per session,
labelled with the name you gave it (`/rename`). Click a pill to jump straight to
that session's tmux window and terminal tab.

Fork of [claude-lights](https://github.com/agate/claude-lights) by agate (MIT),
which supplies the session discovery, status model and tmux jumping. This fork
replaces the dot bar with the notch strip and removes everything that talks to
the network or writes outside the app (see "Security" below).

## Using it

- **Collapsed:** a small extension on the right of the notch shows how many
  sessions are waiting on you (red) and working (amber). Nothing shows when both
  are zero.
- **Expand by hovering:** move the pointer onto the notch; no click. The strip
  stays open while the pointer is anywhere between the top of the screen and the
  bottom of the strip, so diagonal moves to a far pill don't close it. It closes
  shortly after you leave.
- **Pin it open:** ⌃⌥Space toggles "always expanded" (also in the tray menu).
- **Pills:** one per session, in launch order, wrapping onto more rows as
  needed; names are never truncated. The label is the session's `/rename` name;
  sessions never renamed show their project folder, dimmed. Each session gets a
  stable, subtle tinted colour. The status dot uses claude-lights' encoding:
  red waiting for you, amber working, green done, grey idle. The session whose
  pane is focused in the front terminal has a white outline.
- **Hover a pill:** shows Claude's most recent text (up to 8 lines, newest at the
  bottom) and what the session is waiting for. Clicking hides it until the next
  hover. Toggle: "Show transcript preview on hover".
- **Click a pill:** selects the session's tmux window and pane, focuses the
  Terminal or iTerm2 tab showing it, and briefly outlines that window in the
  pill's colour. Works with grouped tmux sessions and after clients are closed
  and re-attached; if no window shows the session, a new terminal window is
  opened and attached to it. Right-click for details and **Close** (confirmed).
- **Tray menu:** session list, Show strip, Always expanded, Strip size
  (Small / Medium / Large), transcript preview, window highlight, Launch at
  Login, Quit.

Screens without a notch get a virtual notch at the top centre with the same
behaviour.

## Security

What it reads: `~/.claude/sessions/*.json` and the tail of transcripts under
`~/.claude/projects` (names, titles, the hover preview). Read only, in process.

What it runs: only `ps` and `tmux`, through one typed launcher
(`Sources/ClaudeLights/Shell.swift`), plus in-process AppleScript to Terminal /
iTerm2 to focus tabs. No login shell, no `osascript`.

What it never does: no network calls, no auto-updater, no telemetry, no iCloud
sync, no writes except its own UserDefaults (and the login item, if you turn it
on). Window positions for the focus outline come from the window list, which
needs no Screen Recording permission.

`scripts/check-no-network.sh` enforces this (network APIs, URLs, updater and
quarantine strings, `Process(` outside `Shell.swift`, `osascript`, `dlopen`,
env-var hooks) and runs before every build.

Removed from claude-lights for this reason: the self-replacing GitHub
auto-updater, iCloud Save/Restore (auto-saved pane command lines every 15 s), the
usage meter (ran `claude -p` on a timer), herdr and VS Code support, and debug
environment hooks. See `docs/fork/PLAN.md` for the review.

## Requirements

- macOS 13+
- Claude Code >= 2.1.207 (earlier versions never report `waiting`)
- tmux, with Apple Terminal or iTerm2 (sessions outside tmux still show and
  jump to their tab)

## Build

```bash
scripts/bundle.sh          # runs the no-network check, builds build/ClaudeLabelBar.app
swift test
cp -R build/ClaudeLabelBar.app /Applications/   # before enabling Launch at Login
```

The app is ad-hoc signed and not notarized. macOS asks once for Automation
permission to control Terminal / iTerm2; that permission can reset after a
rebuild.

## License

MIT, see `LICENSE`. Original work copyright (c) 2026 agate.
