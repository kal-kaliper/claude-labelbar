import XCTest
@testable import ClaudeLightsCore

final class TmuxMapperTests: XCTestCase {
    let sep = TmuxMapper.sep
    private func paneLine(_ tty: String, _ s: String, _ w: String, _ p: String, _ a: String) -> String {
        [tty, s, w, p, a, "0", "@\(w)", "", "1"].joined(separator: sep)
    }
    lazy var panesFixture = [paneLine("/dev/ttys001", "main", "0", "%0", "1"),
                             paneLine("/dev/ttys004", "main", "1", "%1", "1"),
                             paneLine("/dev/ttys007", "work session", "2", "%5", "0")].joined(separator: "\n") + "\n"
    let psFixture = "  783 ttys001\n 9895 ??\n12345 ttys007\n"

    func testParsePanes() {
        let panes = TmuxMapper.parsePanes(panesFixture)
        XCTAssertEqual(panes.count, 3)
        XCTAssertEqual(panes[0], TmuxPane(tty: "/dev/ttys001", sessionName: "main", windowIndex: "0",
                                          paneId: "%0", isActive: true, paneIndex: "0",
                                          windowId: "@0", sessionGroup: "", windowActive: true))
        XCTAssertEqual(panes[2].sessionName, "work session")
    }

    func testParsePidTtysSkipsNoTty() {
        let map = TmuxMapper.parsePidTtys(psFixture)
        XCTAssertEqual(map, [783: "/dev/ttys001", 12345: "/dev/ttys007"])
    }

    func testTargetJoin() {
        let panes = TmuxMapper.parsePanes(panesFixture)
        let map = TmuxMapper.parsePidTtys(psFixture)
        let t = TmuxMapper.target(forPid: 783, pidTtys: map, panes: panes)
        XCTAssertEqual(t?.sessionName, "main")
        XCTAssertEqual(t?.windowIndex, "0")
        XCTAssertNil(TmuxMapper.target(forPid: 9895, pidTtys: map, panes: panes))
        XCTAssertNil(TmuxMapper.target(forPid: 1, pidTtys: map, panes: panes))
    }

    func testParseClients() {
        let out = "/dev/ttys002\(sep)501\(sep)main\(sep)10\n/dev/ttys009\(sep)733\(sep)work session\(sep)20\n"
        let clients = TmuxMapper.parseClients(out)
        XCTAssertEqual(clients.count, 2)
        XCTAssertEqual(clients[0].tty, "/dev/ttys002")
        XCTAssertEqual(clients[0].pid, 501)
        XCTAssertEqual(clients[0].sessionName, "main")
        XCTAssertEqual(clients[1].pid, 733)
        XCTAssertEqual(clients[1].sessionName, "work session")
        XCTAssertEqual(TmuxMapper.parseClients("").count, 0)
        XCTAssertEqual(TmuxMapper.parseClients("/dev/ttys002\(sep)bad\(sep)main\(sep)1\n").count, 0)
    }

    func testEmptyInputs() {
        XCTAssertEqual(TmuxMapper.parsePanes("").count, 0)
        XCTAssertEqual(TmuxMapper.parsePidTtys("").count, 0)
    }
}
