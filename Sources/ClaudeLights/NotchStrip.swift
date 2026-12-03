import AppKit
import ClaudeLightsCore

// MARK: - Panel

/// Borderless, never key, never main. Above the menu bar, so the frame must
/// not be pushed down by AppKit's constraining.
private final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// MARK: - Pill

/// One session: status dot plus label. Click jumps, right-click opens the
/// details menu for THIS pill's session (no hover state involved).
private final class PillView: NSView {
    let session: Session
    var onClick: ((Session) -> Void)?
    var onRightClick: ((Session, NSEvent, NSView) -> Void)?
    var onHover: ((Session, Bool, NSRect) -> Void)?
    private let label = NSTextField(labelWithString: "")
    private var hovering = false { didSet { needsDisplay = true } }

    let scale: StripScale
    /// NSTextField insets its text; without this slack the last glyph or line
    /// of an exactly-measured label would be cut off.
    static let textSlack: CGFloat = 6

    static func font(_ scale: StripScale) -> NSFont {
        .systemFont(ofSize: scale.labelFont, weight: .medium)
    }

    /// Horizontal space the pill spends besides the text.
    static func chrome(_ scale: StripScale) -> CGFloat {
        scale.pillPadH * 2 + scale.dotSize + scale.dotGap + textSlack
    }

    /// The pill's full size. Never truncates: the text is as wide as it needs
    /// to be, and only when that exceeds `maxWidth` does it wrap onto more
    /// lines (the pill grows taller instead).
    static func measure(_ session: Session, scale: StripScale, maxWidth: CGFloat) -> CGSize {
        let text = session.stripLabel as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font(scale)]
        let chrome = chrome(scale)
        let oneLine = ceil(text.size(withAttributes: attrs).width)
        let textWidth = min(oneLine, max(1, maxWidth - chrome))
        let height = ceil(text.boundingRect(with: NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                                            attributes: attrs).height)
        return CGSize(width: ceil(chrome + textWidth),
                      height: max(scale.pillHeight, height + 2 * scale.pillPadV))
    }

    /// The pill's palette style (see `PillPalette`); its text colour is also the tooltip swatch.
    let style: PillPalette.Style

    /// A pill that shows the project dir (never renamed) is drawn at reduced opacity.
    private var dim: CGFloat { session.stripLabelIsFallback ? CGFloat(PillPalette.Style.fallbackOpacity) : 1 }

    static func nsColor(_ c: PillPalette.RGB, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha)
    }

    init(session: Session, scale: StripScale, style: PillPalette.Style) {
        self.session = session
        self.scale = scale
        self.style = style
        super.init(frame: .zero)
        label.stringValue = session.stripLabel
        label.font = Self.font(scale)
        label.textColor = Self.nsColor(style.text, alpha: dim)
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.cell?.wraps = true
        label.cell?.isScrollable = false
        addSubview(label)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Labels would otherwise swallow the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func layout() {
        super.layout()
        let x = scale.pillPadH + scale.dotSize + scale.dotGap
        let w = max(0, bounds.width - x - scale.pillPadH)
        let h = min(bounds.height,
                    ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w,
                                                                height: .greatestFiniteMagnitude)).height ?? 16))
        label.frame = NSRect(x: x, y: (bounds.height - h) / 2, width: w, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = min(bounds.height / 2, scale.pillHeight / 2)
        // The focused pill's 2 pt white outline sits outside the tinted body.
        let inset: CGFloat = session.isOnScreen ? 2 : 0
        let body = bounds.insetBy(dx: inset, dy: inset)
        let bodyRadius = max(0, radius - inset)
        if session.isOnScreen {
            NSColor.white.setStroke()
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                                       xRadius: radius - 1, yRadius: radius - 1)
            outline.lineWidth = 2
            outline.stroke()
        }
        let fillOpacity = hovering ? PillPalette.Style.hoverFillOpacity : PillPalette.Style.fillOpacity
        Self.nsColor(style.fill, alpha: CGFloat(fillOpacity) * dim).setFill()
        NSBezierPath(roundedRect: body, xRadius: bodyRadius, yRadius: bodyRadius).fill()
        // 1 pt border stroked inside the body.
        Self.nsColor(style.border, alpha: CGFloat(PillPalette.Style.borderOpacity) * dim).setStroke()
        let border = NSBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5),
                                  xRadius: max(0, bodyRadius - 0.5), yRadius: max(0, bodyRadius - 0.5))
        border.lineWidth = 1
        border.stroke()
        let dot = NSRect(x: scale.pillPadH, y: (bounds.height - scale.dotSize) / 2,
                         width: scale.dotSize, height: scale.dotSize)
        let icon = StatusIcon.image(for: session.light, diameter: scale.dotSize, margin: 0)
        icon.draw(in: dot, from: .zero, operation: .sourceOver, fraction: dim,
                  respectFlipped: true, hints: nil)
    }

    override func mouseDown(with event: NSEvent) { onClick?(session) }
    override func rightMouseDown(with event: NSEvent) { onRightClick?(session, event, self) }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        onHover?(session, true, window?.convertToScreen(convert(bounds, to: nil)) ?? .zero)
    }
    override func mouseExited(with event: NSEvent) {
        hovering = false
        onHover?(session, false, .zero)
    }
}

// MARK: - Content view

/// Draws the black shape: the notch plus ears at the top, and, when expanded,
/// a strip across the full panel width below the menu bar. Everything outside
/// the shape is transparent AND returns nil from hit-testing.
private final class StripView: NSView {
    var scale = StripScale.medium { didSet { needsLayout = true; needsDisplay = true } }

    var notchHeight: CGFloat = 38 { didSet { needsLayout = true; needsDisplay = true } }
    /// Screen x of the notch's left edge and its width; the view derives its
    /// own coordinates from the window's live frame, so the notch column stays
    /// put while the frame animates.
    var notchScreenMinX: CGFloat = 0 { didSet { needsDisplay = true } }
    var notchWidth: CGFloat = 220 { didSet { needsDisplay = true } }
    /// Width of the right ear (0: just the notch).
    var rightEarWidth: CGFloat = 0 { didSet { needsDisplay = true } }
    /// Target state (the frame animates towards it).
    var expanded = false { didSet { needsDisplay = true } }
    var redCount = 0 { didSet { needsDisplay = true } }
    var workingCount = 0 { didSet { needsDisplay = true } }

    let scroll = NSScrollView()
    private let document = FlippedView()
    private(set) var pills: [PillView] = []
    private var pillOrigins: [CGPoint] = []
    private var pillSizes: [CGSize] = []
    private var contentSize = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        // Vertical only, and only when the content is taller than the strip.
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = .automatic
        scroll.documentView = document
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: shape

    private static func bottomRounded(_ r: CGRect, radius: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let rad = min(radius, r.width / 2, r.height)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rad))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - rad, y: r.maxY), radius: rad)
        p.addLine(to: CGPoint(x: r.minX + rad, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - rad), radius: rad)
        p.closeSubpath()
        return p
    }

    /// The notch plus the right ear, in view coordinates (flipped, top-left).
    private var topRect: CGRect {
        CGRect(x: notchScreenMinX - (window?.frame.minX ?? 0), y: 0,
               width: notchWidth + rightEarWidth, height: notchHeight)
    }

    /// Collapsed: the notch with its right ear. Expanded: the notch column
    /// flowing into one fully rounded rectangle below it (top corners rounded
    /// like the bottom ones).
    private var shapePaths: [CGPath] {
        guard expanded, bounds.height > notchHeight else {
            return [Self.bottomRounded(topRect, radius: 10)]
        }
        let strip = CGRect(x: 0, y: notchHeight, width: bounds.width, height: bounds.height - notchHeight)
        let radius = min(12, strip.height / 2, strip.width / 2)
        // The column reaches 1 pt into the strip so no hairline shows.
        var column = topRect
        column.size.height = notchHeight + 1
        return [CGPath(rect: column, transform: nil),
                CGPath(roundedRect: strip, cornerWidth: radius, cornerHeight: radius, transform: nil)]
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard shapePaths.contains(where: { $0.contains(p) }) else { return nil }
        return super.hitTest(point)
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.black.cgColor)
        shapePaths.forEach { ctx.addPath($0); ctx.fillPath() }
        drawEar()
    }

    /// Items of the right ear, in order: waiting (red) then working (amber).
    static func earItems(red: Int, working: Int) -> [(count: Int, light: LightState)] {
        let all: [(count: Int, light: LightState)] = [(red, LightState.red), (working, LightState.yellow)]
        return all.filter { $0.count > 0 }
    }

    static let earIconGap: CGFloat = 3
    static let earItemGap: CGFloat = 8

    static func earText(_ count: Int, scale: StripScale) -> NSAttributedString {
        NSAttributedString(string: "\(count)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: scale.earFont, weight: .bold),
            .foregroundColor: NSColor.white])
    }

    /// Width of one ear item: icon, gap and digits.
    static func earItemWidth(_ count: Int, scale: StripScale) -> CGFloat {
        scale.earIcon + earIconGap + ceil(earText(count, scale: scale).size().width)
    }

    /// Outer padding of the ear on each side.
    static func earPadding(_ scale: StripScale) -> CGFloat { scale.earWidth * 0.2 }

    private func drawEar() {
        let items = Self.earItems(red: redCount, working: workingCount)
        guard !items.isEmpty else { return }
        let d = scale.earIcon
        var x = topRect.minX + notchWidth + Self.earPadding(scale)
        let cy = notchHeight / 2
        for item in items {
            let icon = StatusIcon.image(for: item.light, diameter: d, margin: 0)
            let text = Self.earText(item.count, scale: scale)
            let ts = text.size()
            icon.draw(in: NSRect(x: x, y: cy - d / 2, width: d, height: d), from: .zero,
                      operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            text.draw(at: NSPoint(x: x + d + Self.earIconGap, y: cy - ts.height / 2))
            x += Self.earItemWidth(item.count, scale: scale) + Self.earItemGap
        }
    }

    // MARK: pills

    /// `origins` are relative to the content box (see `LabelLayout.flow`).
    func setPills(_ views: [PillView], sizes: [CGSize], origins: [CGPoint], contentSize: CGSize) {
        pills.forEach { $0.removeFromSuperview() }
        pills = views
        pillSizes = sizes
        pillOrigins = origins
        self.contentSize = contentSize
        views.forEach { document.addSubview($0) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let top = notchHeight + scale.stripPadV
        let viewport = NSRect(x: scale.stripPadH, y: top,
                              width: max(0, bounds.width - 2 * scale.stripPadH),
                              height: max(0, bounds.height - top - scale.stripPadV))
        scroll.frame = viewport
        // Never wider than the viewport's content, so no horizontal scrolling.
        let docW = max(contentSize.width, viewport.width)
        document.frame = NSRect(x: 0, y: 0, width: docW, height: contentSize.height)
        let dx = (docW - contentSize.width) / 2
        for (i, pill) in pills.enumerated() {
            pill.frame = NSRect(x: dx + pillOrigins[i].x, y: pillOrigins[i].y,
                                width: pillSizes[i].width, height: pillSizes[i].height)
        }
    }
}

/// Top-left origin, so the strip's content starts at the top when it scrolls.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Controller

/// The label strip at the notch: collapsed (always visible) it shows counts of
/// sessions needing you and working; hovering the pointer on it expands it
/// into one pill per session. No click is needed to open it.
final class NotchStrip: NSObject {
    private static let hiddenKey = "stripHidden"
    private static let expandedKey = "stripAlwaysExpanded"
    private static let scaleKey = "stripSize"
    static let previewKey = "transcriptPreview"
    /// Timings, in one place to tune. Our own design choices.
    private static let hoverDelay: TimeInterval = 0.05
    private static let collapseDelay: TimeInterval = 0.4
    private static let expandDuration: TimeInterval = 0.10
    private static let collapseDuration: TimeInterval = 0.12
    private static let screenMargin: CGFloat = 16
    private static let topHotBand: CGFloat = 4

    private let store: SessionStore
    private let panel: StripPanel
    private let view = StripView(frame: .zero)
    private let onJump: (Session) -> Void
    /// Set by AppDelegate: the context menu's Close item (confirms first).
    var onCloseSession: ((Session) -> Void)?

    private(set) var isShown: Bool
    private(set) var alwaysExpanded: Bool
    private(set) var scale: StripScale
    private var hoverExpanded = false
    private var screen: NSScreen?
    private var notch = NSRect.zero
    private var collapsedRect = NSRect.zero
    private var expandedRect = NSRect.zero
    private var renderedSessions: [Session]?
    private var pillSizes: [CGSize] = []
    private var flow = LabelLayout.flow(sizes: [], horizontalSpacing: 0, verticalSpacing: 0, availableWidth: 0)
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var menuOpen = false
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var contextMenu: SessionDetailsMenu?

    private let tooltipPanel: NSPanel
    private let tooltipLabel = NSTextField(labelWithString: "")
    /// The session whose tooltip is open; a finished transcript read only
    /// updates the tooltip while it is still this one.
    private var tooltipSessionId: String?
    private var tooltipAnchor = NSRect.zero
    private var tooltipSuppression = TooltipSuppression()
    /// Palette style per session id, as last assigned to the pills.
    private var pillStyles: [String: PillPalette.Style] = [:]

    /// Hover preview of the transcript (tray toggle; on unless switched off).
    var transcriptPreviewEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.previewKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.previewKey) }
    }

    private var isExpanded: Bool { alwaysExpanded || hoverExpanded }

    init(store: SessionStore, onJump: @escaping (Session) -> Void) {
        self.store = store
        self.onJump = onJump
        let d = UserDefaults.standard
        // Legacy dot-bar preferences.
        ["barOrigin", "barFraction", "barHidden", "barPinnedTopRight"].forEach(d.removeObject(forKey:))
        isShown = !d.bool(forKey: Self.hiddenKey)
        alwaysExpanded = d.bool(forKey: Self.expandedKey)
        scale = StripScale.make(d.string(forKey: Self.scaleKey).flatMap(StripScale.Preset.init) ?? .medium)
        panel = StripPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 38),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        tooltipPanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                               styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        super.init()

        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.contentView = view
        view.scale = scale
        configureTooltipPanel()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in self?.relocate(force: true) }

        // Mouse-moved monitors need no Accessibility permission (only key
        // events do); the local one covers moves over our own panel.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            self?.pointerMoved()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.pointerMoved()
            return event
        }
        relocate(force: true)
    }

    // MARK: public toggles

    func toggleShown() {
        isShown.toggle()
        UserDefaults.standard.set(!isShown, forKey: Self.hiddenKey)
        if !isShown { hoverExpanded = false }
        refresh()
    }

    func toggleAlwaysExpanded() {
        // The hotkey also reveals a hidden strip.
        if !isShown { isShown = true; UserDefaults.standard.set(false, forKey: Self.hiddenKey) }
        setAlwaysExpanded(!alwaysExpanded)
    }

    func setScale(_ preset: StripScale.Preset) {
        guard preset != scale.preset else { return }
        scale = StripScale.make(preset)
        UserDefaults.standard.set(preset.rawValue, forKey: Self.scaleKey)
        applyScale()
    }

    private func applyScale() {
        view.scale = scale
        hideTooltip()
        relocate(force: true) // recomputes the collapsed ears and the pills
    }

    private func setAlwaysExpanded(_ on: Bool) {
        alwaysExpanded = on
        UserDefaults.standard.set(on, forKey: Self.expandedKey)
        refresh()
    }

    // MARK: geometry

    /// The screen under the pointer, else the last one.
    private func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Recompute notch/collapsed rects for `screen`; moves the panel when the
    /// screen changed or `force` is set.
    private func relocate(force: Bool) {
        guard let target = screenUnderPointer() else { return }
        if !force, let current = screen, current.frame == target.frame { return }
        if screen != nil, screen?.frame != target.frame { hoverExpanded = false }
        screen = target
        let frame = target.frame
        notch = StripGeometry.notch(
            screenFrame: frame,
            auxLeftMaxX: target.auxiliaryTopLeftArea?.maxX,
            auxRightMinX: target.auxiliaryTopRightArea?.minX,
            safeTop: target.safeAreaInsets.top,
            menuBarHeight: frame.maxY - target.visibleFrame.maxY)
        view.notchHeight = notch.height
        view.notchScreenMinX = notch.minX
        view.notchWidth = notch.width
        updateCollapsed()
        renderedSessions = nil
        refresh(animated: false)
    }

    /// Recomputes the collapsed shape from the current counts (right ear only,
    /// sized to its content). True when the width changed.
    @discardableResult
    private func updateCollapsed() -> Bool {
        let items = StripView.earItems(red: view.redCount, working: view.workingCount)
        let ear = StripGeometry.rightEarWidth(
            itemWidths: items.map { StripView.earItemWidth($0.count, scale: scale) },
            itemGap: StripView.earItemGap, padding: StripView.earPadding(scale))
        let rect = StripGeometry.collapsed(notch: notch, rightEar: ear)
        guard rect != collapsedRect else { return false }
        collapsedRect = rect
        view.rightEarWidth = ear
        return true
    }

    /// Sizes every pill to its full text, flows them into rows within the
    /// screen's visible width, and derives the expanded panel frame.
    private func computeLayout(for sessions: [Session]) {
        guard let target = screen else { return }
        let avail = StripGeometry.availableWidth(visibleFrame: target.visibleFrame,
                                                 margin: Self.screenMargin) - 2 * scale.stripPadH
        pillSizes = sessions.map { PillView.measure($0, scale: scale, maxWidth: avail) }
        flow = LabelLayout.flow(sizes: pillSizes, horizontalSpacing: scale.spacing,
                                verticalSpacing: scale.rowSpacing, availableWidth: avail)
        let content = CGSize(width: flow.size.width + 2 * scale.stripPadH,
                             height: flow.size.height + 2 * scale.stripPadV)
        expandedRect = StripGeometry.expanded(notch: notch, collapsed: collapsedRect, contentSize: content,
                                              visibleFrame: target.visibleFrame,
                                              margin: Self.screenMargin).frame
    }

    // MARK: refresh

    /// Poll-time and state-change entry point.
    func refresh(animated: Bool = true) {
        guard isShown, screen != nil else {
            hideTooltip()
            panel.orderOut(nil)
            return
        }
        let sessions = store.sessions
        view.redCount = sessions.filter { $0.light == .red }.count
        view.workingCount = sessions.filter { $0.light == .yellow }.count
        if updateCollapsed() { renderedSessions = nil } // the expanded frame depends on it
        if renderedSessions != sessions { computeLayout(for: sessions) }

        if renderedSessions != sessions {
            renderedSessions = sessions
            let slots = PillPalette.assign(labels: sessions.map(\.stripLabel))
            pillStyles = Dictionary(uniqueKeysWithValues: zip(sessions.map(\.id), slots.map { PillPalette.styles[$0] }))
            let pills = sessions.map { session -> PillView in
                let pill = PillView(session: session, scale: scale, style: pillStyles[session.id] ?? PillPalette.styles[0])
                pill.onClick = { [weak self] s in
                    self?.dismissTooltipForClick(s)
                    self?.onJump(s)
                }
                pill.onRightClick = { [weak self] s, event, v in
                    self?.dismissTooltipForClick(s)
                    self?.showContextMenu(for: s, event: event, in: v)
                }
                pill.onHover = { [weak self] s, on, rect in self?.hover(s, on: on, rect: rect) }
                return pill
            }
            view.setPills(pills, sizes: pillSizes, origins: flow.origins, contentSize: flow.size)
        }
        applyShape(animated: animated)
        panel.orderFrontRegardless()
    }

    private func applyShape(animated: Bool) {
        let expand = isExpanded
        let target = expand ? expandedRect : collapsedRect
        view.expanded = expand
        view.scroll.isHidden = false
        if animated && panel.isVisible {
            // The pill fade runs in the same group, so it starts with the frame.
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = expand ? Self.expandDuration : Self.collapseDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
                self.view.scroll.animator().alphaValue = expand ? 1 : 0
            }, completionHandler: { [weak self] in
                guard let self else { return }
                if !self.isExpanded { self.view.scroll.isHidden = true }
            })
        } else {
            panel.setFrame(target, display: true)
            view.scroll.alphaValue = expand ? 1 : 0
            view.scroll.isHidden = !expand
        }
        if !expand { hideTooltip() }
    }

    // MARK: hover state machine

    /// The collapsed shape, inclusive of the screen's top edge, plus the top
    /// band across the notch width.
    private func inHotZone(_ p: NSPoint) -> Bool {
        guard let frame = screen?.frame else { return false }
        let top = NSRect(x: notch.minX, y: frame.maxY - Self.topHotBand, width: notch.width, height: Self.topHotBand)
        return inclusive(collapsedRect, p) || inclusive(top, p)
    }

    /// The collapsed shape and, while expanded, the keep-open zone: the full
    /// strip width from the top of the screen down to the strip's bottom, so a
    /// diagonal move toward a far pill never leaves it (hover tracking only;
    /// the menu-bar band above the strip still takes clicks).
    private func inShape(_ p: NSPoint) -> Bool {
        guard isExpanded, let frame = screen?.frame else { return inclusive(collapsedRect, p) }
        let zone = StripGeometry.keepOpenZone(screenFrame: frame, expanded: expandedRect)
        return inclusive(collapsedRect, p) || inclusive(zone, p)
    }

    private func inclusive(_ r: NSRect, _ p: NSPoint) -> Bool {
        p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY
    }

    private func pointerMoved() {
        guard isShown, !menuOpen else { return }
        relocate(force: false)
        let p = NSEvent.mouseLocation
        if hoverExpanded {
            if inShape(p) {
                collapseWork?.cancel(); collapseWork = nil
            } else if collapseWork == nil {
                schedule(&collapseWork, after: Self.collapseDelay) { [weak self] in
                    guard let self else { return }
                    self.collapseWork = nil
                    guard !self.menuOpen, !self.inShape(NSEvent.mouseLocation) else { return }
                    self.hoverExpanded = false
                    self.applyShape(animated: true)
                }
            }
        } else {
            if inHotZone(p) {
                if expandWork == nil {
                    schedule(&expandWork, after: Self.hoverDelay) { [weak self] in
                        guard let self else { return }
                        self.expandWork = nil
                        guard self.isShown, self.inHotZone(NSEvent.mouseLocation) else { return }
                        self.hoverExpanded = true
                        self.applyShape(animated: true)
                    }
                }
            } else {
                expandWork?.cancel(); expandWork = nil
            }
        }
    }

    private func schedule(_ slot: inout DispatchWorkItem?, after delay: TimeInterval, _ block: @escaping () -> Void) {
        let work = DispatchWorkItem(block: block)
        slot = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: tooltip and context menu

    private func configureTooltipPanel() {
        tooltipPanel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        tooltipPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        tooltipPanel.isOpaque = false
        tooltipPanel.backgroundColor = .clear
        tooltipPanel.hasShadow = true
        tooltipPanel.ignoresMouseEvents = true
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 6
        effect.layer?.masksToBounds = true
        tooltipLabel.maximumNumberOfLines = 0
        tooltipLabel.lineBreakMode = .byWordWrapping
        tooltipLabel.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(tooltipLabel)
        NSLayoutConstraint.activate([
            tooltipLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 8),
            tooltipLabel.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -8),
            tooltipLabel.topAnchor.constraint(equalTo: effect.topAnchor, constant: 4),
            tooltipLabel.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -4),
        ])
        tooltipPanel.contentView = effect
    }

    private func hideTooltip() {
        tooltipSessionId = nil
        tooltipPanel.orderOut(nil)
    }

    /// A click hides the tooltip now; clearing `tooltipSessionId` also makes
    /// a transcript read still in flight drop its result.
    private func dismissTooltipForClick(_ session: Session) {
        tooltipSuppression.click(session.id)
        hideTooltip()
    }

    private func hover(_ session: Session, on: Bool, rect: NSRect) {
        guard on else { tooltipSuppression.exit(session.id); hideTooltip(); return }
        guard tooltipSuppression.hover(session.id) else { hideTooltip(); return }
        tooltipSessionId = session.id
        tooltipAnchor = rect
        showTooltip(session, preview: nil)
        guard transcriptPreviewEnabled else { return }
        // Read on hover only, off the main thread; nothing is kept afterwards.
        let url = TranscriptReader.transcriptURL(cwd: session.cwd, sessionId: session.id)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let preview = TranscriptPreviewParser.load(from: url)
            DispatchQueue.main.async {
                guard let self, self.tooltipSessionId == session.id,
                      self.transcriptPreviewEnabled, !preview.isEmpty else { return }
                self.showTooltip(session, preview: preview)
            }
        }
    }

    /// Header lines (title, summary), then the optional preview: the waiting
    /// reason, then Claude's newest text (8 lines max, oldest cut with "…").
    private func tooltipContent(_ session: Session, preview: TranscriptPreview?) -> NSAttributedString {
        let size = scale.tooltipFont
        let width = scale.tooltipWrapWidth
        let font = NSFont.systemFont(ofSize: size)
        let bold = NSFont.systemFont(ofSize: size, weight: .semibold)
        let dim = NSColor.labelColor.withAlphaComponent(0.72)
        let out = NSMutableAttributedString()
        // Swatch of the pill's colour, tying the tooltip to its pill.
        if let style = pillStyles[session.id] {
            out.append(NSAttributedString(string: "\u{25A0} ", attributes: [.font: font, .foregroundColor: PillView.nsColor(style.text)]))
        }
        out.append(NSAttributedString(string: session.tooltipText(),
                                      attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        func visualLines(_ s: NSAttributedString) -> Int {
            let h = s.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                   options: [.usesLineFragmentOrigin, .usesFontLeading]).height
            let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
            return Int((h / lineHeight).rounded())
        }
        if let preview {
            if session.light == .red, let waiting = session.waitingFor, !waiting.isEmpty {
                out.append(NSAttributedString(string: "\nWaiting: \(waiting)",
                                              attributes: [.font: bold, .foregroundColor: dim]))
            }
            let body = TranscriptPreviewParser.limitTail(preview.text, maxLines: 8) { candidate in
                visualLines(NSAttributedString(string: candidate, attributes: [.font: font]))
            }
            out.append(NSAttributedString(string: "\n"))
            out.append(NSAttributedString(string: body, attributes: [.font: font, .foregroundColor: dim]))
        }
        return out
    }

    private func showTooltip(_ session: Session, preview: TranscriptPreview?) {
        tooltipLabel.attributedStringValue = tooltipContent(session, preview: preview)
        tooltipLabel.preferredMaxLayoutWidth = scale.tooltipWrapWidth
        let fit = tooltipLabel.sizeThatFits(NSSize(width: scale.tooltipWrapWidth,
                                                   height: CGFloat.greatestFiniteMagnitude))
        let size = NSSize(width: ceil(fit.width) + 16, height: ceil(fit.height) + 8)
        tooltipPanel.setContentSize(size)
        var x = tooltipAnchor.midX - size.width / 2
        var y = panel.frame.minY - size.height - 6
        // Keep the whole tooltip on screen, whatever the preview adds.
        if let v = (screen ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, v.minX + 4), max(v.minX + 4, v.maxX - size.width - 4))
            y = min(max(y, v.minY + 4), max(v.minY + 4, v.maxY - size.height - 4))
        }
        tooltipPanel.setFrameOrigin(NSPoint(x: x, y: y))
        tooltipPanel.orderFrontRegardless()
    }

    /// Right-click: the menu is for the clicked pill's own session.
    private func showContextMenu(for session: Session, event: NSEvent, in pill: NSView) {
        hideTooltip()
        let details = SessionDetailsMenu(session: session) { [weak self] in self?.onCloseSession?($0) }
        contextMenu = details
        menuOpen = true
        NSMenu.popUpContextMenu(details.populatedMenu(), with: event, for: pill)
        menuOpen = false
        pointerMoved() // collapse if the pointer left while the menu was up
    }
}
