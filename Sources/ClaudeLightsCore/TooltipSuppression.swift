import Foundation

/// Whether a pill's hover tooltip may show. A click on a pill hides its
/// tooltip, and it stays hidden while the pointer remains over that pill;
/// it returns on the next hover of any pill after the pointer left it.
/// (A rebuilt pill view reports a fresh "entered" for the same session
/// without a prior "exited", so the pill id, not the event, carries the state.)
public struct TooltipSuppression: Equatable, Sendable {
    private var suppressed: String?

    public init() {}

    /// The pointer entered pill `id`; true when its tooltip may show.
    public mutating func hover(_ id: String) -> Bool {
        if suppressed == id { return false }
        suppressed = nil
        return true
    }

    /// Pill `id` was clicked (either button).
    public mutating func click(_ id: String) { suppressed = id }

    /// The pointer left pill `id`.
    public mutating func exit(_ id: String) {
        if suppressed == id { suppressed = nil }
    }
}
