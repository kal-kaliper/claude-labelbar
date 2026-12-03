import Foundation
import CoreGraphics

/// Flow layout of the strip's pills: rows, left to right in input order, each
/// row centred horizontally. Pure geometry: the caller measures the pills
/// (wrapping any text that is wider than `availableWidth` onto more lines, so
/// no pill is ever wider than that) and applies the returned origins.
public struct FlowLayoutResult: Equatable, Sendable {
    /// One origin per pill, in input order, relative to the content box's
    /// top-left corner (y grows downwards).
    public let origins: [CGPoint]
    /// Bounding size of the content: widest row by total height of all rows.
    public let size: CGSize
    /// Pill index ranges, one per row.
    public let rows: [Range<Int>]
}

public enum LabelLayout {
    /// Breaks `sizes` into rows that each fit `availableWidth` (a pill that
    /// does not fit on the current row starts a new one; a pill alone on its
    /// row is never split), centres every row inside the widest row, and
    /// stacks rows `verticalSpacing` apart. Pills in a row are top-aligned
    /// within the row's height (the tallest pill).
    public static func flow(sizes: [CGSize], horizontalSpacing: CGFloat, verticalSpacing: CGFloat,
                            availableWidth: CGFloat) -> FlowLayoutResult {
        guard !sizes.isEmpty else {
            return FlowLayoutResult(origins: [], size: .zero, rows: [])
        }
        var rows: [Range<Int>] = []
        var start = 0, rowWidth: CGFloat = 0
        for (i, size) in sizes.enumerated() {
            let needed = i == start ? size.width : rowWidth + horizontalSpacing + size.width
            if i > start, needed > availableWidth {
                rows.append(start..<i)
                start = i
                rowWidth = size.width
            } else {
                rowWidth = needed
            }
        }
        rows.append(start..<sizes.count)

        func width(of row: Range<Int>) -> CGFloat {
            row.reduce(0) { $0 + sizes[$1].width } + horizontalSpacing * CGFloat(row.count - 1)
        }
        let contentWidth = rows.map(width(of:)).max() ?? 0
        var origins = [CGPoint](repeating: .zero, count: sizes.count)
        var y: CGFloat = 0
        for row in rows {
            var x = (contentWidth - width(of: row)) / 2
            for i in row {
                origins[i] = CGPoint(x: x, y: y)
                x += sizes[i].width + horizontalSpacing
            }
            y += row.map { sizes[$0].height }.max() ?? 0
            y += verticalSpacing
        }
        let contentHeight = y - verticalSpacing
        return FlowLayoutResult(origins: origins, size: CGSize(width: contentWidth, height: contentHeight),
                                rows: rows)
    }
}

/// The expanded strip's panel frame and whether its content must scroll.
public struct ExpandedStrip: Equatable, Sendable {
    public let frame: CGRect
    /// True when the content is taller than the room above the bottom of the
    /// visible frame; the strip then scrolls vertically (never horizontally).
    public let scrollsVertically: Bool
}

/// Screen geometry of the notch strip. All rects use AppKit's bottom-left
/// origin; every strip rect is flush with the top edge of the screen.
public enum StripGeometry {
    /// The notch (or the virtual one on a screen without a notch).
    /// `auxLeftMaxX`/`auxRightMinX` are `NSScreen.auxiliaryTop{Left,Right}Area`
    /// edges (nil without a notch); `safeTop` is `safeAreaInsets.top`;
    /// `menuBarHeight` is `frame.maxY - visibleFrame.maxY`.
    public static func notch(screenFrame: CGRect, auxLeftMaxX: CGFloat?, auxRightMinX: CGFloat?,
                             safeTop: CGFloat, menuBarHeight: CGFloat,
                             virtualWidth: CGFloat = 200) -> CGRect {
        if let l = auxLeftMaxX, let r = auxRightMinX, r > l, safeTop > 0 {
            return CGRect(x: l, y: screenFrame.maxY - safeTop, width: r - l, height: safeTop)
        }
        let height = menuBarHeight > 0 ? menuBarHeight : 24
        return CGRect(x: screenFrame.midX - virtualWidth / 2, y: screenFrame.maxY - height,
                      width: virtualWidth, height: height)
    }

    /// The notch widened by a right ear only (the left side never grows).
    /// A `rightEar` of 0 leaves just the notch.
    public static func collapsed(notch: CGRect, rightEar: CGFloat) -> CGRect {
        CGRect(x: notch.minX, y: notch.minY, width: notch.width + max(0, rightEar), height: notch.height)
    }

    /// Width of the right ear for the items it shows (red count, working
    /// count), each given as its own content width (icon, gap and digits):
    /// the items side by side with `itemGap` between them and `padding` on
    /// both outer sides; 0 when there is nothing to show.
    public static func rightEarWidth(itemWidths: [CGFloat], itemGap: CGFloat, padding: CGFloat) -> CGFloat {
        guard !itemWidths.isEmpty else { return 0 }
        return itemWidths.reduce(0, +) + itemGap * CGFloat(itemWidths.count - 1) + 2 * padding
    }

    /// While expanded, the pointer keeps the strip open anywhere in this
    /// rectangle: the expanded strip's full width, from the very top of the
    /// screen (the menu-bar band above the strip included) down to its
    /// bottom. Hover tracking only: the band stays the menu bar's for clicks.
    public static func keepOpenZone(screenFrame: CGRect, expanded: CGRect) -> CGRect {
        CGRect(x: expanded.minX, y: expanded.minY, width: expanded.width,
               height: max(0, screenFrame.maxY - expanded.minY))
    }

    /// Width the expanded strip may use: the visible frame minus a margin on
    /// each side.
    public static func availableWidth(visibleFrame: CGRect, margin: CGFloat) -> CGFloat {
        max(0, visibleFrame.width - 2 * margin)
    }

    /// Panel frame when expanded: centred on the notch (nudged to stay inside
    /// the margins), `contentSize` below the notch (padding included), never
    /// narrower than the collapsed shape, never wider than
    /// `availableWidth`, and never extending below `visibleFrame`. When the
    /// content would reach below it, the height is capped there and
    /// `scrollsVertically` is set.
    public static func expanded(notch: CGRect, collapsed: CGRect, contentSize: CGSize,
                                visibleFrame: CGRect, margin: CGFloat) -> ExpandedStrip {
        let cap = max(collapsed.width, availableWidth(visibleFrame: visibleFrame, margin: margin))
        let width = min(max(contentSize.width, collapsed.width), cap)
        var x = notch.midX - width / 2
        x = min(max(x, visibleFrame.minX + margin), visibleFrame.maxX - margin - width)
        // Always cover the collapsed shape (the right ear makes it asymmetric).
        x = max(min(x, collapsed.minX), collapsed.maxX - width)

        let wanted = notch.height + contentSize.height
        let room = notch.maxY - visibleFrame.minY
        let height = min(wanted, max(room, notch.height))
        return ExpandedStrip(frame: CGRect(x: x, y: notch.maxY - height, width: width, height: height),
                             scrollsVertically: wanted > height)
    }
}
