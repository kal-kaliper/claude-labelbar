import XCTest
@testable import ClaudeLightsCore

final class FocusGlowTests: XCTestCase {
    private let h = 1000.0 // main display height

    func testMainDisplayOnly() {
        // Window at the top-left of the main display, 300x200.
        let r = FocusGlow.appKitRect(fromCG: CGRect(x: 100, y: 0, width: 300, height: 200), mainDisplayHeight: h)
        XCTAssertEqual(r, CGRect(x: 100, y: 800, width: 300, height: 200))
        // Window at the bottom edge.
        let b = FocusGlow.appKitRect(fromCG: CGRect(x: 0, y: 800, width: 300, height: 200), mainDisplayHeight: h)
        XCTAssertEqual(b, CGRect(x: 0, y: 0, width: 300, height: 200))
    }

    func testSecondaryAbove() {
        // Display above the main one: CG y is negative, AppKit y exceeds the main height.
        let r = FocusGlow.appKitRect(fromCG: CGRect(x: 50, y: -600, width: 400, height: 500), mainDisplayHeight: h)
        XCTAssertEqual(r, CGRect(x: 50, y: 1100, width: 400, height: 500))
    }

    func testSecondaryLeft() {
        let r = FocusGlow.appKitRect(fromCG: CGRect(x: -1200, y: 100, width: 800, height: 600), mainDisplayHeight: h)
        XCTAssertEqual(r, CGRect(x: -1200, y: 300, width: 800, height: 600))
    }

    func testSecondaryRight() {
        let r = FocusGlow.appKitRect(fromCG: CGRect(x: 1800, y: 40, width: 500, height: 300), mainDisplayHeight: h)
        XCTAssertEqual(r, CGRect(x: 1800, y: 660, width: 500, height: 300))
    }

    func testSecondaryBelow() {
        // Display below the main one: CG y beyond the main height, AppKit y negative.
        let r = FocusGlow.appKitRect(fromCG: CGRect(x: 20, y: 1100, width: 400, height: 300), mainDisplayHeight: h)
        XCTAssertEqual(r, CGRect(x: 20, y: -400, width: 400, height: 300))
    }

    func testConversionRoundTrips() {
        let cg = CGRect(x: -300, y: -250, width: 640, height: 480)
        let ak = FocusGlow.appKitRect(fromCG: cg, mainDisplayHeight: h)
        // Converting back with the same formula is its own inverse on the origin edge.
        let back = FocusGlow.appKitRect(fromCG: CGRect(x: ak.minX, y: ak.minY, width: ak.width, height: ak.height),
                                        mainDisplayHeight: h)
        XCTAssertEqual(back, cg)
    }

    func testOutset() {
        XCTAssertEqual(FocusGlow.outset(CGRect(x: 10, y: 20, width: 100, height: 50), by: 6),
                       CGRect(x: 4, y: 14, width: 112, height: 62))
    }

    func testStability() {
        let a = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertTrue(FocusGlow.isStable(a, a))
        XCTAssertTrue(FocusGlow.isStable(a, a.offsetBy(dx: 0.4, dy: 0)))
        XCTAssertFalse(FocusGlow.isStable(a, a.offsetBy(dx: 3, dy: 0)))
        XCTAssertFalse(FocusGlow.isStable(a, CGRect(x: 0, y: 0, width: 100, height: 120)))
        XCTAssertFalse(FocusGlow.isStable(nil, a))
        XCTAssertFalse(FocusGlow.isStable(a, nil))
    }

    func testColor() {
        let c = FocusGlow.color(hue: 200)
        XCTAssertEqual(c, PillPalette.RGB(h: 200, s: 0.70, l: 0.65))
        XCTAssertEqual(FocusGlow.color(hue: nil).r, 0.9)
    }
}
