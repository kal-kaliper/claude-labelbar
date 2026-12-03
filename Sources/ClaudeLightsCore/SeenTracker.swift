import Foundation

/// Tracks which idle (green) sessions the user has already looked at.
/// A session counts as seen when the user jumped to it from the app, or when
/// it was the focused pane of the focused tmux window while the terminal app
/// was frontmost. Leaving green (busy/waiting again) resets it.
public enum SeenTracker {
    /// - Parameters:
    ///   - seen: previously seen session ids
    ///   - greens: ids currently in the green family
    ///   - visible: ids currently on screen in front of the user
    ///   - all: all current session ids (for pruning gone sessions)
    public static func update(seen: Set<String>,
                              greens: Set<String>,
                              visible: Set<String>,
                              all: Set<String>) -> Set<String> {
        var next = seen.intersection(all)
        next.subtract(all.subtracting(greens))
        next.formUnion(visible.intersection(greens))
        return next
    }

    /// Ids of the sessions the user is actually looking at.
    ///
    /// Window granularity is not enough: a split window shows several panes
    /// at once, so every session in it would be marked read together even
    /// though only one was focused. `focusedPaneIds` holds only the focused
    /// pane of the window the focused client shows (ids, so grouped sessions
    /// cannot confuse it; see `TmuxJump.focusedPaneIds`). A session with no
    /// pane id is never focused, the conservative choice.
    public static func focusedIds(sessions: [Session], focusedPaneIds: Set<String>) -> Set<String> {
        Set(sessions.compactMap { session in
            session.tmuxPane.flatMap { focusedPaneIds.contains($0) ? session.id : nil }
        })
    }
}
