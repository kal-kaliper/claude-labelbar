import AppKit
import ClaudeLightsCore

/// Borderless, never key, never main, click-through; AppKit must not push the
/// frame away from the menu bar or notch.
private final class GlowPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Rounded stroke plus a soft outer glow, drawn by one shape layer.
private final class GlowView: NSView {
    private let shape = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(shape)
        shape.fillColor = nil
        shape.lineWidth = CGFloat(FocusGlow.strokeWidth)
        shape.shadowOffset = .zero
        shape.shadowRadius = CGFloat(FocusGlow.glowRadius)
        shape.shadowOpacity = 0.95
    }
    required init?(coder: NSCoder) { fatalError() }

    /// `windowRect` is the target window in this view's coordinates.
    func update(windowRect: CGRect, color: NSColor) {
        let line = FocusGlow.outset(windowRect, by: FocusGlow.strokeOutset)
        let radius = CGFloat(FocusGlow.cornerRadius + FocusGlow.strokeOutset)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = CGPath(roundedRect: line, cornerWidth: radius, cornerHeight: radius, transform: nil)
        shape.strokeColor = color.cgColor
        shape.shadowColor = color.cgColor
        CATransaction.commit()
    }
}

/// The temporary outline around the window a jump just brought forward.
/// Main thread only. One reused panel; a new `show` cancels the previous one.
final class FocusGlowController {
    static let key = "focusGlow"
    /// Tray toggle "Highlight window after jump"; on unless switched off.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Room around the window for the stroke and its blur, inside the panel.
    private static let panelOutset = 6.0 + FocusGlow.glowRadius

    private let panel: GlowPanel
    private let view = GlowView(frame: .zero)
    /// Bumped by every show/cancel; stale polls and fades check it.
    private var generation = 0

    init() {
        panel = GlowPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating // below the notch strip (.mainMenu + 3)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        panel.contentView = view
    }

    /// Waits for the terminal's front window to stop moving, then glows.
    /// Shows nothing when no window of `pid` is found.
    func show(pid: pid_t, hue: Double?) {
        generation += 1
        let token = generation
        hide()
        poll(pid: pid, hue: hue, token: token, previous: nil, started: Date())
    }

    private func poll(pid: pid_t, hue: Double?, token: Int, previous: CGRect?, started: Date) {
        guard token == generation else { return }
        let current = Self.frontWindowBounds(pid: pid)
        let timedOut = Date().timeIntervalSince(started) >= FocusGlow.pollTimeout
        if let current, FocusGlow.isStable(previous, current) || timedOut {
            display(cgBounds: current, hue: hue, token: token)
        } else if timedOut {
            return // never found: show nothing
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + FocusGlow.pollInterval) { [weak self] in
                self?.poll(pid: pid, hue: hue, token: token, previous: current, started: started)
            }
        }
    }

    /// Bounds only (no window names, no Screen Recording permission): first
    /// layer-0 window of `pid` in front-to-back order.
    private static func frontWindowBounds(pid: pid_t) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  rect.width > 1, rect.height > 1 else { continue }
            return rect
        }
        return nil
    }

    private func display(cgBounds: CGRect, hue: Double?, token: Int) {
        // Index 0 is the main display (the one with the menu bar).
        guard let mainHeight = NSScreen.screens.first?.frame.height else { return }
        let windowRect = FocusGlow.appKitRect(fromCG: cgBounds, mainDisplayHeight: Double(mainHeight))
        let frame = FocusGlow.outset(windowRect, by: Self.panelOutset)
        let c = FocusGlow.color(hue: hue)
        let color = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        panel.setFrame(frame, display: false)
        // The view fills the panel; the window sits panelOutset inside it.
        view.frame = NSRect(origin: .zero, size: frame.size)
        view.update(windowRect: CGRect(x: Self.panelOutset, y: Self.panelOutset,
                                       width: windowRect.width, height: windowRect.height), color: color)
        setAlpha(1, duration: 0)
        panel.orderFrontRegardless()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            DispatchQueue.main.asyncAfter(deadline: .now() + FocusGlow.reducedMotionSeconds) { [weak self] in
                guard let self, token == self.generation else { return }
                self.panel.orderOut(nil)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + FocusGlow.holdSeconds) { [weak self] in
            guard let self, token == self.generation else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = FocusGlow.fadeSeconds
                self.panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, token == self.generation else { return }
                self.panel.orderOut(nil)
            })
        }
    }

    private func setAlpha(_ value: CGFloat, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            panel.animator().alphaValue = value
        }
    }

    private func hide() {
        setAlpha(1, duration: 0) // also cancels an in-flight fade
        panel.orderOut(nil)
    }
}
