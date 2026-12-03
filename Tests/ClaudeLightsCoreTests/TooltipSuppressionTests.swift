import XCTest
@testable import ClaudeLightsCore

final class TooltipSuppressionTests: XCTestCase {
    func testHoverShowsByDefault() {
        var s = TooltipSuppression()
        XCTAssertTrue(s.hover("a"))
    }

    func testClickHidesUntilPointerLeavesAndReenters() {
        var s = TooltipSuppression()
        XCTAssertTrue(s.hover("a"))
        s.click("a")
        XCTAssertFalse(s.hover("a")) // rebuilt pill re-enters without an exit
        s.exit("a")
        XCTAssertTrue(s.hover("a"))
    }

    func testMovingToAnotherPillIsANewHover() {
        var s = TooltipSuppression()
        s.click("a")
        XCTAssertTrue(s.hover("b"))
        XCTAssertTrue(s.hover("a")) // suppression ended when another pill was hovered
    }

    func testExitOfAnotherPillKeepsSuppression() {
        var s = TooltipSuppression()
        s.click("a")
        s.exit("b")
        XCTAssertFalse(s.hover("a"))
    }
}
