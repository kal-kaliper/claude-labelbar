import XCTest
@testable import ClaudeLightsCore

final class PillPaletteTests: XCTestCase {
    func testTextReadableOnEffectiveFillForAllHues() {
        let black = PillPalette.RGB(r: 0, g: 0, b: 0)
        XCTAssertEqual(PillPalette.styles.count, 10)
        XCTAssertEqual(PillPalette.hues, [200, 265, 10, 150, 38, 320, 220, 175, 25, 240])
        for (i, st) in PillPalette.styles.enumerated() {
            for opacity in [PillPalette.Style.fillOpacity, PillPalette.Style.hoverFillOpacity] {
                let effective = st.fill.composited(alpha: opacity, over: black)
                XCTAssertGreaterThanOrEqual(PillPalette.RGB.contrast(st.text, effective), 4.5,
                                            "hue \(PillPalette.hues[i]) at \(opacity)")
            }
        }
    }

    func testHslConversion() {
        let red = PillPalette.RGB(h: 0, s: 1, l: 0.5)
        XCTAssertEqual(red.r, 1, accuracy: 1e-9); XCTAssertEqual(red.g, 0, accuracy: 1e-9)
        let teal = PillPalette.RGB(h: 180, s: 1, l: 0.25)
        XCTAssertEqual(teal.r, 0, accuracy: 1e-9); XCTAssertEqual(teal.g, 0.5, accuracy: 1e-9)
        XCTAssertEqual(teal.b, 0.5, accuracy: 1e-9)
    }

    func testHashIsDeterministicAcrossRuns() {
        // Fixed expectations: FNV-1a 64 of "a" and "" (published test vectors).
        XCTAssertEqual(PillPalette.fnv1a(""), 0xcbf29ce484222325)
        XCTAssertEqual(PillPalette.fnv1a("a"), 0xaf63dc4c8601ec8c)
        XCTAssertEqual(PillPalette.assign(labels: ["alpha", "beta"]), PillPalette.assign(labels: ["alpha", "beta"]))
    }

    func testSameLabelSameColour() {
        let a = PillPalette.assign(labels: ["x", "y", "x"])
        XCTAssertEqual(a[0], a[2])
        XCTAssertNotEqual(a[0], a[1])
    }

    func testPreferredSlotWhenAlone() {
        let preferred = Int(PillPalette.fnv1a("solo") % 10)
        XCTAssertEqual(PillPalette.assign(labels: ["solo"]), [preferred])
    }

    func testCollisionTakesNextFreeSlotAndEarlierKeepsItsOwn() {
        // Find two labels with the same preferred slot.
        var seen: [Int: String] = [:]
        var pair: (String, String)?
        for i in 0..<200 {
            let l = "label\(i)"
            let p = Int(PillPalette.fnv1a(l) % 10)
            if let other = seen[p] { pair = (other, l); break }
            seen[p] = l
        }
        let (first, second) = pair!
        let p = Int(PillPalette.fnv1a(first) % 10)
        XCTAssertEqual(PillPalette.assign(labels: [first, second]), [p, (p + 1) % 10])
    }

    func testAllDistinctUpToTenAndRepeatsBeyond() {
        let ten = PillPalette.assign(labels: (0..<10).map { "s\($0)" })
        XCTAssertEqual(Set(ten).count, 10)
        let twelve = PillPalette.assign(labels: (0..<12).map { "s\($0)" })
        XCTAssertEqual(twelve.count, 12)
        XCTAssertTrue(twelve.allSatisfy { (0..<10).contains($0) })
        XCTAssertEqual(Array(twelve.prefix(10)), ten)
    }
}
