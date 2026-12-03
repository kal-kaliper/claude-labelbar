import Foundation
import CoreGraphics

/// Every size in the expanded strip (and the collapsed ears), derived from one
/// preset. These are our own design choices, not external limits. Medium is
/// the reference; Large is Medium x1.2 and Small is Medium x0.8, except that
/// font sizes are the rounded values 19 and 13.
public struct StripScale: Equatable, Sendable {
    public enum Preset: String, CaseIterable, Sendable {
        case small, medium, large

        public var title: String {
            switch self {
            case .small: return "Small"
            case .medium: return "Medium"
            case .large: return "Large"
            }
        }
    }

    public let preset: Preset
    /// Label font size (medium weight).
    public let labelFont: CGFloat
    /// Minimum pill height (a single line of text).
    public let pillHeight: CGFloat
    /// Status dot diameter inside a pill.
    public let dotSize: CGFloat
    /// Horizontal pill padding (each side).
    public let pillPadH: CGFloat
    /// Vertical padding around wrapped text inside a pill.
    public let pillPadV: CGFloat
    /// Gap between the dot and the text.
    public let dotGap: CGFloat
    /// Horizontal gap between pills.
    public let spacing: CGFloat
    /// Vertical gap between rows.
    public let rowSpacing: CGFloat
    /// Padding between the strip's edge and the pills (each side / top, bottom).
    public let stripPadH: CGFloat
    public let stripPadV: CGFloat
    /// Hover tooltip font size.
    public let tooltipFont: CGFloat
    /// Hover tooltip wrap width (text area, in points).
    public let tooltipWrapWidth: CGFloat
    /// Collapsed-shape ear: count font (bold), icon size, and ear width.
    public let earFont: CGFloat
    public let earIcon: CGFloat
    public let earWidth: CGFloat

    public static let medium = StripScale(.medium)
    public static let small = StripScale(.small)
    public static let large = StripScale(.large)

    public static func make(_ preset: Preset) -> StripScale { StripScale(preset) }

    private init(_ preset: Preset) {
        let f: CGFloat
        switch preset {
        case .small: f = 0.8
        case .medium: f = 1
        case .large: f = 1.2
        }
        self.preset = preset
        labelFont = [Preset.small: 13, .medium: 16, .large: 19][preset]!
        pillHeight = 32 * f
        dotSize = 12 * f
        pillPadH = 12 * f
        pillPadV = 6 * f
        dotGap = 8 * f
        spacing = 8 * f
        rowSpacing = 8 * f
        stripPadH = 12 * f
        stripPadV = 8 * f
        tooltipFont = 13 * f
        tooltipWrapWidth = 560 * f
        earFont = 15 * f
        earIcon = 14 * f
        earWidth = 40 * f
    }
}
