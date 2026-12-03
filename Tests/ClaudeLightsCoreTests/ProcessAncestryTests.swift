import XCTest
@testable import ClaudeLightsCore

final class ProcessAncestryTests: XCTestCase {
    private let ps = """
        1     0
      100     1
      200   100
      300   200
      400   300
    """

    func testChainWalksUpAndStopsBeforeLaunchd() {
        let a = ProcessAncestry.parse(ps)
        XCTAssertEqual(a.chain(from: 400), [400, 300, 200, 100])
    }

    func testUnknownPidYieldsItselfOnly() {
        XCTAssertEqual(ProcessAncestry.parse(ps).chain(from: 999), [999])
    }

    func testCycleTerminates() {
        let a = ProcessAncestry(parents: [5: 6, 6: 5])
        XCTAssertEqual(a.chain(from: 5), [5, 6])
    }

    func testLimit() {
        XCTAssertEqual(ProcessAncestry.parse(ps).chain(from: 400, limit: 2), [400, 300])
    }

    func testIgnoresMalformedLines() {
        XCTAssertEqual(ProcessAncestry.parse("junk\n 7 8\n").chain(from: 7), [7, 8])
    }
}
