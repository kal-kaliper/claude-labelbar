import XCTest
@testable import ClaudeLightsCore

final class StripScaleTests: XCTestCase {
    func testMediumIsTheSpecifiedReference() {
        let m = StripScale.medium
        XCTAssertEqual(m.labelFont, 16)
        XCTAssertEqual(m.pillHeight, 32)
        XCTAssertEqual(m.dotSize, 12)
        XCTAssertEqual(m.pillPadH, 12)
        XCTAssertEqual(m.spacing, 8)
        XCTAssertEqual(m.rowSpacing, 8)
        XCTAssertEqual(m.tooltipFont, 13)
        XCTAssertEqual(m.tooltipWrapWidth, 560)
        XCTAssertEqual(StripScale.large.tooltipWrapWidth, 672, accuracy: 0.001)
        XCTAssertEqual(m.earFont, 15)
        XCTAssertEqual(m.earIcon, 14)
    }

    func testLargeAndSmallScaleEverythingFromMedium() {
        XCTAssertEqual(StripScale.large.labelFont, 19)
        XCTAssertEqual(StripScale.small.labelFont, 13)
        let m = StripScale.medium
        for (s, f) in [(StripScale.large, 1.2), (StripScale.small, 0.8)] as [(StripScale, CGFloat)] {
            XCTAssertEqual(s.pillHeight, m.pillHeight * f, accuracy: 0.001)
            XCTAssertEqual(s.dotSize, m.dotSize * f, accuracy: 0.001)
            XCTAssertEqual(s.pillPadH, m.pillPadH * f, accuracy: 0.001)
            XCTAssertEqual(s.spacing, m.spacing * f, accuracy: 0.001)
            XCTAssertEqual(s.rowSpacing, m.rowSpacing * f, accuracy: 0.001)
            XCTAssertEqual(s.stripPadV, m.stripPadV * f, accuracy: 0.001)
        }
    }

    func testOrderedAndEarsFitTheNotchHeight() {
        let all = StripScale.Preset.allCases.map(StripScale.make)
        XCTAssertEqual(all.map(\.labelFont), all.map(\.labelFont).sorted())
        for s in all {
            // The 38 pt notch must hold the ear icon and a line of count text.
            XCTAssertLessThan(s.earIcon, 38)
            XCTAssertLessThan(ceil(s.earFont * 1.25), 38)
            XCTAssertGreaterThan(s.pillHeight, s.labelFont)
            // Two-digit count + icon + gap fit in the ear.
            XCTAssertLessThanOrEqual(s.earIcon + 3 + s.earFont * 1.3, s.earWidth)
        }
    }
}
