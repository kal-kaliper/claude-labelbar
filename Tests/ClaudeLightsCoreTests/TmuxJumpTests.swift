import XCTest
@testable import ClaudeLightsCore

final class TmuxJumpTests: XCTestCase {
    private let sep = TmuxMapper.sep

    private func pane(_ p: String, _ w: String, _ idx: String, _ s: String, _ g: String = "",
                      tty: String = "", active: Bool = true, windowActive: Bool = true) -> TmuxPane {
        TmuxPane(tty: tty, sessionName: s, windowIndex: idx, paneId: p, isActive: active,
                 windowId: w, sessionGroup: g, windowActive: windowActive)
    }
    private func client(_ tty: String, _ pid: Int, _ s: String, _ act: Int) -> TmuxClient {
        TmuxClient(tty: tty, pid: pid, sessionName: s, activity: act)
    }

    func testParse() {
        let c = TmuxMapper.parseClients("/dev/ttys001\(sep)42\(sep)cc-view-3\(sep)1700\n/dev/x\(sep)bad\(sep)s\(sep)1\n")
        XCTAssertEqual(c, [client("/dev/ttys001", 42, "cc-view-3", 1700)])
        func line(_ p: String, _ w: String, _ s: String, _ g: String, _ pa: String = "1", _ wa: String = "1") -> String {
            ["/dev/ttys9", s, "3", p, pa, "0", w, g, wa].joined(separator: sep)
        }
        let p = TmuxMapper.parsePanes([line("%5", "@2", "cc-projects", "cc-projects"),
                                       line("%5", "@2", "cc-view-3", "cc-projects"),
                                       line("%9", "@4", "solo", "", "0", "0")].joined(separator: "\n") + "\n")
        XCTAssertEqual(p.count, 3)
        XCTAssertEqual(p[2].windowId, "@4")
        XCTAssertEqual(p[2].sessionGroup, "")
        XCTAssertFalse(p[2].isActive)
        XCTAssertFalse(p[2].windowActive)
        XCTAssertEqual(p[1].sessionGroup, "cc-projects")
    }

    func testFocusedPaneIdsUsesTheClientsOwnSessionView() {
        // Grouped: the client is on cc-view-3, whose current window is @2 (pane %5 active),
        // while cc-projects currently shows @1.
        let panes = [pane("%5", "@2", "3", "cc-view-3", "cc-projects"),
                     pane("%6", "@2", "3", "cc-view-3", "cc-projects", active: false),
                     pane("%7", "@1", "2", "cc-view-3", "cc-projects", windowActive: false),
                     pane("%7", "@1", "2", "cc-projects", "cc-projects"),
                     pane("%5", "@2", "3", "cc-projects", "cc-projects", windowActive: false)]
        let clients = [client("/dev/ttys3", 30, "cc-view-3", 1), client("/dev/ttys4", 40, "cc-projects", 1)]
        XCTAssertEqual(TmuxJump.focusedPaneIds(focusedTTY: "/dev/ttys3", clients: clients, panes: panes), ["%5"])
        XCTAssertEqual(TmuxJump.focusedPaneIds(focusedTTY: "/dev/ttys4", clients: clients, panes: panes), ["%7"])
        XCTAssertTrue(TmuxJump.focusedPaneIds(focusedTTY: "/dev/other", clients: clients, panes: panes).isEmpty)
        XCTAssertTrue(TmuxJump.focusedPaneIds(focusedTTY: nil, clients: clients, panes: panes).isEmpty)
    }

    func testPlainAttach() {
        let plan = TmuxJump.plan(paneId: "%1", fallbackSession: nil, fallbackWindowIndex: nil,
                                 clients: [client("/dev/ttys1", 10, "work", 5)],
                                 panes: [pane("%1", "@1", "0", "work")])
        XCTAssertEqual(plan, .focusClient(client("/dev/ttys1", 10, "work", 5), windowTarget: "work:@1", paneId: "%1"))
    }

    func testGroupedViewClientIsUsedNotHijackedOther() {
        // Window lives in cc-projects and its view cc-view-3. Another client shows an unrelated session.
        let panes = [pane("%5", "@2", "3", "cc-projects", "cc-projects"),
                     pane("%5", "@2", "3", "cc-view-3", "cc-projects"),
                     pane("%8", "@7", "0", "other")]
        let clients = [client("/dev/ttys2", 20, "other", 900),
                       client("/dev/ttys3", 30, "cc-view-3", 100)]
        let plan = TmuxJump.plan(paneId: "%5", fallbackSession: nil, fallbackWindowIndex: nil,
                                 clients: clients, panes: panes)
        XCTAssertEqual(plan, .focusClient(clients[1], windowTarget: "cc-view-3:@2", paneId: "%5"))
    }

    func testAllClientsGoneAttachesNewWindowToOriginalSession() {
        let panes = [pane("%5", "@2", "3", "cc-view-3", "cc-projects"),
                     pane("%5", "@2", "3", "cc-projects", "cc-projects")]
        let plan = TmuxJump.plan(paneId: "%5", fallbackSession: nil, fallbackWindowIndex: nil,
                                 clients: [], panes: panes)
        XCTAssertEqual(plan, .attachNew(session: "cc-projects", windowId: "@2", paneId: "%5"))
    }

    func testClientOnUnrelatedSessionIsNeverRetargeted() {
        let plan = TmuxJump.plan(paneId: "%1", fallbackSession: nil, fallbackWindowIndex: nil,
                                 clients: [client("/dev/ttys9", 9, "other", 1)],
                                 panes: [pane("%1", "@1", "0", "cc-a"), pane("%2", "@2", "0", "other")])
        XCTAssertEqual(plan, .attachNew(session: "cc-a", windowId: "@1", paneId: "%1"))
    }

    func testReattachedWithNewTtysUsesCurrentClients() {
        let panes = [pane("%1", "@1", "0", "cc-a")]
        let plan = TmuxJump.plan(paneId: "%1", fallbackSession: nil, fallbackWindowIndex: nil,
                                 clients: [client("/dev/ttys44", 777, "cc-a", 1)], panes: panes)
        XCTAssertEqual(plan, .focusClient(client("/dev/ttys44", 777, "cc-a", 1), windowTarget: "cc-a:@1", paneId: "%1"))
    }

    func testDestroyedViewSessionDropsOutOfEntries() {
        // The remembered view is gone from list-panes; only the original remains.
        let plan = TmuxJump.plan(paneId: "%5", fallbackSession: nil, fallbackWindowIndex: nil,
                                 clients: [client("/dev/ttys5", 5, "cc-view-9", 1)],
                                 panes: [pane("%5", "@2", "3", "cc-projects", "cc-projects")])
        XCTAssertEqual(plan, .attachNew(session: "cc-projects", windowId: "@2", paneId: "%5"))
    }

    func testTwoClientsShowingSameWindowPicksMostRecent() {
        let panes = [pane("%5", "@2", "3", "cc-projects", "cc-projects"),
                     pane("%5", "@2", "3", "cc-view-1", "cc-projects")]
        let a = client("/dev/ttys1", 1, "cc-projects", 100)
        let b = client("/dev/ttys2", 2, "cc-view-1", 200)
        let plan = TmuxJump.plan(paneId: "%5", fallbackSession: nil, fallbackWindowIndex: nil,
                                 clients: [a, b], panes: panes)
        XCTAssertEqual(plan, .focusClient(b, windowTarget: "cc-view-1:@2", paneId: "%5"))
    }

    func testGoneAndFallbackByWindowIndex() {
        XCTAssertEqual(TmuxJump.plan(paneId: "%404", fallbackSession: nil, fallbackWindowIndex: nil,
                                     clients: [], panes: [pane("%1", "@1", "0", "a")]), .gone)
        let plan = TmuxJump.plan(paneId: nil, fallbackSession: "a", fallbackWindowIndex: "2",
                                 clients: [], panes: [pane("%1", "@1", "0", "a"), pane("%3", "@3", "2", "a")])
        XCTAssertEqual(plan, .attachNew(session: "a", windowId: "@3", paneId: "%3"))
    }

    func testShellQuote() {
        XCTAssertEqual(TmuxJump.shellQuote("plain"), "'plain'")
        XCTAssertEqual(TmuxJump.shellQuote("it's"), "'it'\\''s'")
        XCTAssertEqual(TmuxJump.shellQuote("a b;$x\"`"), "'a b;$x\"`'")
    }

    func testAttachCommandQuotesHostileSessionName() {
        let cmd = TmuxJump.attachCommand(tmuxPath: "/opt/homebrew/bin/tmux", session: "my 'x'; $(rm)",
                                         windowId: "@2", paneId: "%5")
        XCTAssertEqual(cmd, "'/opt/homebrew/bin/tmux' attach-session -t '=my '\\''x'\\''; $(rm)' \\; select-window -t '@2' \\; select-pane -t '%5'")
    }
}
