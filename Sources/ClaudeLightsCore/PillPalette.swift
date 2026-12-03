import Foundation

/// Fill colours for the strip pills, so a session is recognised by colour at
/// a glance. Pure: AppKit only turns the components into `NSColor`.
public enum PillPalette {
    public struct RGB: Equatable, Sendable {
        public let r: Double, g: Double, b: Double // sRGB, 0...1

        public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

        /// From HSL: `h` in degrees, `s` and `l` in 0...1.
        public init(h: Double, s: Double, l: Double) {
            let c = (1 - abs(2 * l - 1)) * s
            let hp = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
            let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
            let (r1, g1, b1): (Double, Double, Double)
            switch hp {
            case ..<1: (r1, g1, b1) = (c, x, 0)
            case ..<2: (r1, g1, b1) = (x, c, 0)
            case ..<3: (r1, g1, b1) = (0, c, x)
            case ..<4: (r1, g1, b1) = (0, x, c)
            case ..<5: (r1, g1, b1) = (x, 0, c)
            default:   (r1, g1, b1) = (c, 0, x)
            }
            let m = l - c / 2
            self.init(r: r1 + m, g: g1 + m, b: b1 + m)
        }

        /// This colour at `alpha` over `background`.
        public func composited(alpha: Double, over background: RGB) -> RGB {
            RGB(r: r * alpha + background.r * (1 - alpha),
                g: g * alpha + background.g * (1 - alpha),
                b: b * alpha + background.b * (1 - alpha))
        }

        /// WCAG 2.x relative luminance.
        var luminance: Double {
            func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        }

        /// WCAG contrast ratio between two colours.
        public static func contrast(_ a: RGB, _ b: RGB) -> Double {
            let (hi, lo) = (max(a.luminance, b.luminance), min(a.luminance, b.luminance))
            return (hi + 0.05) / (lo + 0.05)
        }
    }

    /// "Tinted glass" (chosen from docs/fork/palettes.html, option F): a
    /// translucent tint of one hue over the black strip. Our own design
    /// choice, not an external limit.
    public struct Style: Equatable, Sendable {
        public let fill: RGB     // used at `fillOpacity` (`hoverFillOpacity` on hover)
        public let border: RGB   // used at `borderOpacity`
        public let text: RGB     // opaque
        public static let fillOpacity = 0.16
        public static let hoverFillOpacity = 0.26
        public static let borderOpacity = 0.35
        /// Whole-pill opacity of a never-renamed (project-dir label) pill.
        public static let fallbackOpacity = 0.60
    }

    /// Hue in degrees for each palette slot.
    public static let hues: [Double] = [200, 265, 10, 150, 38, 320, 220, 175, 25, 240]

    public static let styles: [Style] = hues.map {
        Style(fill: RGB(h: $0, s: 0.60, l: 0.55),
              border: RGB(h: $0, s: 0.60, l: 0.65),
              text: RGB(h: $0, s: 0.45, l: 0.85))
    }

    /// FNV-1a, 64 bit, over the UTF-8 bytes. Deterministic across launches,
    /// unlike `hashValue`, which Swift randomises per process.
    static func fnv1a(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return h
    }

    /// Palette index per session, in the order given (launch order). A label
    /// prefers its hash slot; when an earlier, different label holds it, the
    /// next free slot is taken. Sessions sharing a label share a colour. With
    /// more distinct labels than colours, the extra ones repeat their
    /// preferred slot.
    public static func assign(labels: [String]) -> [Int] {
        let n = hues.count
        var byLabel: [String: Int] = [:]
        var taken = Set<Int>()
        return labels.map { label in
            if let index = byLabel[label] { return index }
            let preferred = Int(fnv1a(label) % UInt64(n))
            var index = preferred
            if taken.count < n {
                while taken.contains(index) { index = (index + 1) % n }
            }
            taken.insert(index)
            byLabel[label] = index
            return index
        }
    }
}
