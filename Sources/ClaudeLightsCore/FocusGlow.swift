import Foundation
import CoreGraphics

/// Pure geometry and colour for the temporary glow around the window a jump
/// brought forward. AppKit only draws it (`FocusGlowController`).
public enum FocusGlow {
    // Our own design choices (not external limits).
    public static let strokeWidth: Double = 3
    public static let cornerRadius: Double = 12
    public static let glowRadius: Double = 10
    /// How far the stroke's centre line sits outside the window edge.
    public static let strokeOutset: Double = 3
    public static let holdSeconds: Double = 0.35
    public static let fadeSeconds: Double = 0.8
    /// Reduce Motion: no fade, shown for this long, then hidden.
    public static let reducedMotionSeconds: Double = 0.9
    public static let pollInterval: Double = 0.03
    public static let pollTimeout: Double = 0.4

    /// CoreGraphics window bounds (global, origin top-left of the MAIN
    /// display, y down) to AppKit global coordinates (origin bottom-left of
    /// the main display, y up). Both spaces are anchored to the main display,
    /// so only the main display's height matters; displays above/left of it
    /// have negative CG y/x (AppKit: y above its height / negative x).
    public static func appKitRect(fromCG r: CGRect, mainDisplayHeight: Double) -> CGRect {
        CGRect(x: r.minX, y: mainDisplayHeight - r.maxY, width: r.width, height: r.height)
    }

    public static func outset(_ r: CGRect, by d: Double) -> CGRect { r.insetBy(dx: -d, dy: -d) }

    /// Two reads agree (sub-point jitter ignored). Nil never counts as stable.
    public static func isStable(_ a: CGRect?, _ b: CGRect?, tolerance: Double = 0.5) -> Bool {
        guard let a, let b else { return false }
        return abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// The session's pill hue at high saturation, hsl(h, 70%, 65%); a neutral
    /// light grey when the session's hue is unknown.
    public static func color(hue: Double?) -> PillPalette.RGB {
        guard let hue else { return PillPalette.RGB(r: 0.9, g: 0.9, b: 0.9) }
        return PillPalette.RGB(h: hue, s: 0.70, l: 0.65)
    }
}
