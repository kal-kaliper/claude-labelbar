import Foundation

public enum JumpPlan: Equatable, Sendable {
    /// A client already shows the window: select it in that client's own
    /// session (`sessionName:windowId`), then focus the client's tab.
    case focusClient(TmuxClient, windowTarget: String, paneId: String)
    /// No client shows the window: open a new terminal window attached to
    /// `session`, never retargeting an existing client.
    case attachNew(session: String, windowId: String, paneId: String)
    /// The pane no longer exists.
    case gone
}

public enum TmuxJump {
    /// Panes (as seen through each session) that are the focused pane of
    /// their window's session-current window, in the session shown by the
    /// client on `focusedTTY`. These are the panes the user is looking at.
    public static func focusedPaneIds(focusedTTY: String?, clients: [TmuxClient],
                                      panes: [TmuxPane]) -> Set<String> {
        guard let focusedTTY, let client = clients.first(where: { $0.tty == focusedTTY }) else { return [] }
        return Set(panes.filter {
            $0.sessionName == client.sessionName && $0.windowActive && $0.isActive
        }.map(\.paneId))
    }

    /// Decides how to bring `paneId` on screen. `fallbackSession`/`fallbackWindowIndex`
    /// are used only when the session has no recorded pane id.
    public static func plan(paneId: String?, fallbackSession: String?, fallbackWindowIndex: String?,
                            clients: [TmuxClient], panes: [TmuxPane]) -> JumpPlan {
        let entries: [TmuxPane]
        if let paneId {
            entries = panes.filter { $0.paneId == paneId }
        } else {
            entries = panes.filter { $0.sessionName == fallbackSession && $0.windowIndex == fallbackWindowIndex }
        }
        guard let first = entries.first else { return .gone }
        // Window ids are server-unique, so every entry shares them.
        let windowId = first.windowId
        let pane = paneId ?? first.paneId
        let sessions = Set(entries.map(\.sessionName))

        // Most recently active client whose current session contains the window.
        // `max` keeps the earliest of equal values, so ties are stable.
        let showing = clients.filter { sessions.contains($0.sessionName) }
        if let best = showing.max(by: { $0.activity < $1.activity }) {
            return .focusClient(best, windowTarget: "\(best.sessionName):\(windowId)", paneId: pane)
        }
        return .attachNew(session: attachSession(from: entries), windowId: windowId, paneId: pane)
    }

    /// Session to attach a fresh terminal to. A group's original session is
    /// the one named like the group; the others are typically per-terminal
    /// views (often `destroy-unattached`), so prefer the original.
    public static func attachSession(from entries: [TmuxPane]) -> String {
        let original = entries.first { $0.sessionGroup.isEmpty || $0.sessionName == $0.sessionGroup }
        return (original ?? entries[0]).sessionName
    }

    /// POSIX single-quote quoting: safe for any bytes except NUL.
    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Command line typed into a new terminal window. `\;` is tmux's own
    /// command separator, escaped so the shell passes it through.
    public static func attachCommand(tmuxPath: String, session: String, windowId: String,
                                     paneId: String) -> String {
        [shellQuote(tmuxPath), "attach-session", "-t", shellQuote("=" + session),
         "\\;", "select-window", "-t", shellQuote(windowId),
         "\\;", "select-pane", "-t", shellQuote(paneId)].joined(separator: " ")
    }
}
