import XCTest
@testable import ClaudeLightsCore

final class FlowLayoutTests: XCTestCase {
    let hs: CGFloat = 6, vs: CGFloat = 6

    func flow(_ sizes: [CGSize], available: CGFloat) -> FlowLayoutResult {
        LabelLayout.flow(sizes: sizes, horizontalSpacing: hs, verticalSpacing: vs, availableWidth: available)
    }

    func testEmpty() {
        let r = flow([], available: 500)
        XCTAssertEqual(r.size, .zero)
        XCTAssertTrue(r.origins.isEmpty)
        XCTAssertTrue(r.rows.isEmpty)
    }

    func testRowsFillLeftToRightInOrderThenWrap() {
        let sizes = [CGSize](repeating: CGSize(width: 100, height: 26), count: 5)
        // 3 pills = 312; a 4th would need 418 > 350.
        let r = flow(sizes, available: 350)
        XCTAssertEqual(r.rows, [0..<3, 3..<5])
        XCTAssertEqual(r.size, CGSize(width: 312, height: 26 + vs + 26))
        XCTAssertEqual(r.origins[0], CGPoint(x: 0, y: 0))
        XCTAssertEqual(r.origins[2], CGPoint(x: 212, y: 0))
        // Second row has 2 pills (206 wide) centred in 312.
        XCTAssertEqual(r.origins[3], CGPoint(x: 53, y: 32))
        XCTAssertEqual(r.origins[4], CGPoint(x: 159, y: 32))
    }

    func testRowHeightIsTallestPill() {
        let r = flow([CGSize(width: 100, height: 26), CGSize(width: 100, height: 70),
                      CGSize(width: 100, height: 26)], available: 210)
        XCTAssertEqual(r.rows, [0..<2, 2..<3])
        XCTAssertEqual(r.origins[2].y, 70 + vs)
        XCTAssertEqual(r.size.height, 70 + vs + 26)
    }
}

/// Frame math for the expanded strip on the machines it has to work on.
/// Run at every size preset (see the subclasses below).
class StripGeometryTests: XCTestCase {
    func testCollapsedHasNoLeftEarAndGrowsOnlyOnTheRight() {
        let notch = CGRect(x: 790, y: 1131, width: 220, height: 38)
        XCTAssertEqual(StripGeometry.collapsed(notch: notch, rightEar: 0), notch)
        XCTAssertEqual(StripGeometry.collapsed(notch: notch, rightEar: 50),
                       CGRect(x: 790, y: 1131, width: 270, height: 38))
    }

    func testRightEarWidthFollowsTheCounts() {
        XCTAssertEqual(StripGeometry.rightEarWidth(itemWidths: [], itemGap: 8, padding: 8), 0)
        XCTAssertEqual(StripGeometry.rightEarWidth(itemWidths: [26], itemGap: 8, padding: 8), 42)
        XCTAssertEqual(StripGeometry.rightEarWidth(itemWidths: [26, 35], itemGap: 8, padding: 8), 85)
    }

    func testKeepOpenZoneReachesTheTopOfTheScreenAcrossTheStrip() {
        let frame = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let strip = CGRect(x: 400, y: 900, width: 1000, height: 269) // flush with the top
        let zone = StripGeometry.keepOpenZone(screenFrame: frame, expanded: strip)
        XCTAssertEqual(zone, CGRect(x: 400, y: 900, width: 1000, height: 269))
        // Beside the notch, inside the menu-bar band: in the zone.
        XCTAssertTrue(zone.contains(CGPoint(x: 450, y: 1165)))
        XCTAssertFalse(zone.contains(CGPoint(x: 399, y: 1165)))
        XCTAssertFalse(zone.contains(CGPoint(x: 900, y: 899)))
        // A strip that does not touch the top still reaches it.
        let low = StripGeometry.keepOpenZone(screenFrame: frame, expanded: CGRect(x: 400, y: 900, width: 1000, height: 200))
        XCTAssertEqual(low.maxY, 1169)
    }

    func testExpandedStripAlwaysCoversTheAsymmetricCollapsedShape() {
        let frame = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let visible = CGRect(x: 0, y: 70, width: 1800, height: 1061)
        let notch = CGRect(x: 790, y: 1131, width: 220, height: 38)
        let collapsed = StripGeometry.collapsed(notch: notch, rightEar: 90)
        let strip = StripGeometry.expanded(notch: notch, collapsed: collapsed,
                                           contentSize: CGSize(width: 330, height: 60),
                                           visibleFrame: visible, margin: 16).frame
        XCTAssertLessThanOrEqual(strip.minX, collapsed.minX)
        XCTAssertGreaterThanOrEqual(strip.maxX, collapsed.maxX)
        XCTAssertEqual(frame.maxY, strip.maxY)
    }

    var scale: StripScale { .medium }
    let margin: CGFloat = 16
    var pad: CGFloat { scale.stripPadH }
    var padV: CGFloat { scale.stripPadV }
    var ear: CGFloat { scale.earWidth }
    var hs: CGFloat { scale.spacing }
    var vs: CGFloat { scale.rowSpacing }
    var rowH: CGFloat { scale.pillHeight }

    struct Screen {
        let frame: CGRect, visible: CGRect, notch: CGRect, collapsed: CGRect
    }

    /// Built-in display measured on 2026-12-03: 1800x1169, notch 790..1010,
    /// safe top 38, Dock at the bottom (70 pt).
    var notchScreen: Screen {
        let frame = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let visible = CGRect(x: 0, y: 70, width: 1800, height: 1169 - 70 - 38)
        let notch = StripGeometry.notch(screenFrame: frame, auxLeftMaxX: 790, auxRightMinX: 1010,
                                        safeTop: 38, menuBarHeight: 38)
        return Screen(frame: frame, visible: visible, notch: notch,
                      collapsed: StripGeometry.collapsed(notch: notch, rightEar: ear))
    }

    /// External 2560x1440 display: no notch, 25 pt menu bar, no Dock inset.
    var externalScreen: Screen {
        let frame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let visible = CGRect(x: 0, y: 0, width: 2560, height: 1440 - 25)
        let notch = StripGeometry.notch(screenFrame: frame, auxLeftMaxX: nil, auxRightMinX: nil,
                                        safeTop: 0, menuBarHeight: 25)
        return Screen(frame: frame, visible: visible, notch: notch,
                      collapsed: StripGeometry.collapsed(notch: notch, rightEar: ear))
    }

    /// Lays out `sizes` on `screen` the way the app does and returns the flow
    /// and the panel frame.
    func place(_ sizes: [CGSize], on s: Screen) -> (flow: FlowLayoutResult, strip: ExpandedStrip, avail: CGFloat) {
        let avail = StripGeometry.availableWidth(visibleFrame: s.visible, margin: margin) - 2 * pad
        let flow = LabelLayout.flow(sizes: sizes, horizontalSpacing: hs, verticalSpacing: vs, availableWidth: avail)
        let content = CGSize(width: flow.size.width + 2 * pad, height: flow.size.height + 2 * padV)
        let strip = StripGeometry.expanded(notch: s.notch, collapsed: s.collapsed, contentSize: content,
                                           visibleFrame: s.visible, margin: margin)
        return (flow, strip, avail)
    }

    func assertOnScreen(_ r: CGRect, _ s: Screen, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(r.minX, s.visible.minX + margin - 0.001, file: file, line: line)
        XCTAssertLessThanOrEqual(r.maxX, s.visible.maxX - margin + 0.001, file: file, line: line)
        XCTAssertGreaterThanOrEqual(r.minY, s.visible.minY - 0.001, file: file, line: line)
        XCTAssertEqual(r.maxY, s.frame.maxY, accuracy: 0.001, "flush with the top edge", file: file, line: line)
    }

    func assertRowsCentredAndInside(_ f: FlowLayoutResult, _ sizes: [CGSize], avail: CGFloat,
                                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(f.size.width, avail + 0.001, file: file, line: line)
        for row in f.rows {
            let left = f.origins[row.lowerBound].x
            let last = row.upperBound - 1
            let right = f.size.width - (f.origins[last].x + sizes[last].width)
            XCTAssertEqual(left, right, accuracy: 0.001, "row \(row) centred", file: file, line: line)
            XCTAssertGreaterThanOrEqual(left, -0.001, file: file, line: line)
        }
        // Launch order preserved: rows are contiguous and cover every pill.
        XCTAssertEqual(f.rows.flatMap { Array($0) }, Array(0..<sizes.count), file: file, line: line)
    }

    func testNotchScreenGeometry() {
        let s = notchScreen
        XCTAssertEqual(s.notch, CGRect(x: 790, y: 1131, width: 220, height: 38))
        XCTAssertEqual(s.collapsed, CGRect(x: 790, y: 1131, width: 220 + ear, height: 38))
        XCTAssertEqual(StripGeometry.availableWidth(visibleFrame: s.visible, margin: margin), 1768)
    }

    func testOnePillOnNotchScreenStaysCollapsedWidthAndFootprint() {
        let s = notchScreen
        let sizes = [CGSize(width: 60, height: rowH)]
        let (flow, strip, avail) = place(sizes, on: s)
        XCTAssertEqual(flow.rows, [0..<1])
        XCTAssertEqual(flow.origins, [.zero])
        XCTAssertFalse(strip.scrollsVertically)
        // 120 + padding is narrower than the collapsed shape: it keeps that width.
        XCTAssertEqual(strip.frame.width, s.collapsed.width, accuracy: 0.001)
        // The collapsed shape is notch + right ear, so the strip keeps its footprint.
        XCTAssertEqual(strip.frame.minX, s.collapsed.minX, accuracy: 0.001)
        // Height: notch + one row + padding, hanging from the top edge.
        XCTAssertEqual(strip.frame.height, 38 + rowH + 2 * padV, accuracy: 0.001)
        assertOnScreen(strip.frame, s)
        assertRowsCentredAndInside(flow, sizes, avail: avail)
    }

    func testTwentyMixedPillsWrapIntoRowsAndFitOnNotchScreen() {
        let s = notchScreen
        let sizes = (0..<20).map { CGSize(width: CGFloat(80 + (($0 * 53) % 260)), height: rowH) }
        let (flow, strip, avail) = place(sizes, on: s)
        XCTAssertGreaterThan(flow.rows.count, 1, "20 pills of this size need several rows")
        for row in flow.rows {
            let w = row.reduce(0) { $0 + sizes[$1].width } + hs * CGFloat(row.count - 1)
            XCTAssertLessThanOrEqual(w, avail + 0.001)
        }
        assertRowsCentredAndInside(flow, sizes, avail: avail)
        XCTAssertEqual(flow.size.height, CGFloat(flow.rows.count) * rowH + CGFloat(flow.rows.count - 1) * vs, accuracy: 0.001)
        XCTAssertFalse(strip.scrollsVertically)
        XCTAssertEqual(strip.frame.height, 38 + flow.size.height + 2 * padV, accuracy: 0.001, "grows to fit all rows")
        XCTAssertLessThanOrEqual(strip.frame.width, 1768)
        XCTAssertEqual(strip.frame.midX, s.notch.midX, accuracy: 0.001, "centred on the notch")
        assertOnScreen(strip.frame, s)
    }

    func testTwentyMixedPillsOnExternalScreenNoNotch() {
        let s = externalScreen
        XCTAssertEqual(s.notch, CGRect(x: 1180, y: 1415, width: 200, height: 25))
        let sizes = (0..<20).map { CGSize(width: CGFloat(80 + (($0 * 53) % 260)), height: rowH) }
        let (flow, strip, avail) = place(sizes, on: s)
        XCTAssertEqual(avail, 2560 - 32 - 2 * pad, accuracy: 0.001)
        assertRowsCentredAndInside(flow, sizes, avail: avail)
        XCTAssertFalse(strip.scrollsVertically)
        XCTAssertEqual(strip.frame.height, 25 + flow.size.height + 2 * padV, accuracy: 0.001)
        XCTAssertEqual(strip.frame.midX, 1280, accuracy: 0.001)
        assertOnScreen(strip.frame, s)
    }

    func testSingle3000PointLabelWrapsInsideAvailableWidth() {
        for s in [notchScreen, externalScreen] {
            let avail = StripGeometry.availableWidth(visibleFrame: s.visible, margin: margin) - 2 * pad
            // The app caps the pill at `avail` and wraps the text: 3000 pt of
            // text over the room left by the dot and padding.
            let chrome = 2 * scale.pillPadH + scale.dotSize + scale.dotGap
            let lines = ceil(3000 / (avail - chrome))
            let size = CGSize(width: avail, height: lines * scale.labelFont * 1.2 + 2 * scale.pillPadV)
            let (flow, strip, _) = place([size], on: s)
            XCTAssertEqual(flow.rows, [0..<1])
            XCTAssertEqual(flow.origins, [.zero])
            XCTAssertEqual(flow.size.width, size.width, accuracy: 0.001)
            XCTAssertEqual(flow.size.height, size.height, accuracy: 0.001)
            XCTAssertLessThanOrEqual(size.width, avail, "no pill wider than the available width")
            XCTAssertEqual(strip.frame.width, StripGeometry.availableWidth(visibleFrame: s.visible, margin: margin))
            XCTAssertEqual(strip.frame.minX, s.visible.minX + margin, accuracy: 0.001)
            XCTAssertEqual(strip.frame.maxX, s.visible.maxX - margin, accuracy: 0.001)
            XCTAssertGreaterThan(lines, 1)
            XCTAssertFalse(strip.scrollsVertically)
            assertOnScreen(strip.frame, s)
        }
    }

    func testStripNeverExtendsBelowVisibleFrameAndScrollsVertically() {
        let s = notchScreen
        // Absurd: 100 rows of full-width pills.
        let sizes = [CGSize](repeating: CGSize(width: 1700, height: rowH), count: 100)
        let (_, strip, _) = place(sizes, on: s)
        XCTAssertTrue(strip.scrollsVertically)
        XCTAssertEqual(strip.frame.minY, s.visible.minY, accuracy: 0.001)
        XCTAssertEqual(strip.frame.maxY, s.frame.maxY, accuracy: 0.001)
        assertOnScreen(strip.frame, s)
    }

    func testStripNearTheEdgeIsNudgedInsideTheMargins() {
        // A notch near the left edge (hypothetical): the wide strip must still
        // keep 16 pt from the left and right.
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 762)
        let notch = CGRect(x: 100, y: 762, width: 100, height: 38)
        let collapsed = StripGeometry.collapsed(notch: notch, rightEar: ear)
        let strip = StripGeometry.expanded(notch: notch, collapsed: collapsed,
                                           contentSize: CGSize(width: 900, height: 60),
                                           visibleFrame: visible, margin: margin)
        XCTAssertEqual(strip.frame.minX, margin)
        XCTAssertEqual(strip.frame.maxX, 916)
        XCTAssertLessThanOrEqual(strip.frame.maxX, frame.maxX - margin)
    }
}

final class StripGeometryLargeTests: StripGeometryTests { override var scale: StripScale { .large } }
final class StripGeometrySmallTests: StripGeometryTests { override var scale: StripScale { .small } }
