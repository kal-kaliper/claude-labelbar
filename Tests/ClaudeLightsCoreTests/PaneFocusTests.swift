import XCTest
@testable import ClaudeLightsCore

/// A split tmux window shows several panes at once, but only the focused pane
/// has actually been read. These cover the pane-level half of that check.
final class PaneFocusTests: XCTestCase {
    private func session(_ id: String, window: String, pane: String?,
                         light: LightState = .green) -> Session {
        Session(id: id, pid: 1, cwd: "/tmp/\(id)", projectName: id, derivedName: id,
                light: light, statusText: "idle", statusUpdatedAt: nil,
                tmuxSession: "main", tmuxWindow: window, tmuxPane: pane)
    }

    /// The reported bug: two panes in one window, one focused: the other one
    /// must NOT be marked read just because it shares the window.
    func testOnlyTheFocusedPaneInAWindowIsFocused() {
        let sessions = [session("a", window: "0", pane: "%0"),
                        session("b", window: "0", pane: "%1")]
        XCTAssertEqual(SeenTracker.focusedIds(sessions: sessions, focusedPaneIds: ["%0"]), ["a"])
    }

    func testNoFocusedTerminalMeansNothingFocused() {
        let sessions = [session("a", window: "0", pane: "%0")]
        XCTAssertTrue(SeenTracker.focusedIds(sessions: sessions, focusedPaneIds: []).isEmpty)
    }

    /// No pane id (not in tmux, or tmux lookup failed) must never auto-mark.
    func testSessionWithoutPaneIdIsNeverFocused() {
        XCTAssertTrue(SeenTracker.focusedIds(sessions: [session("a", window: "0", pane: nil)],
                                             focusedPaneIds: ["%0"]).isEmpty)
    }
}
