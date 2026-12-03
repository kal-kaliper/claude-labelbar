import AppKit
import ServiceManagement
import ClaudeLightsCore

final class StatusItemController: NSObject {
    var onJump: ((Session) -> Void)?
    /// Session to close (the ⌥ alternate of a session row); confirms first.
    var onCloseSession: ((Session) -> Void)?
    var onToggleBar: (() -> Void)?
    var onToggleExpanded: (() -> Void)?
    var isBarShown: () -> Bool = { true }
    var isAlwaysExpanded: () -> Bool = { false }
    var isTranscriptPreviewOn: () -> Bool = { true }
    var onToggleTranscriptPreview: (() -> Void)?
    var stripSize: () -> StripScale.Preset = { .medium }
    var onSetStripSize: ((StripScale.Preset) -> Void)?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var sessions: [Session] = []
    /// ⌥ submenus of the open menu; items target them weakly.
    private var detailMenus: [SessionDetailsMenu] = []
    /// Disabled last session row explaining the ⌥ alternates.
    private static let optionHint = "Hold ⌥ for details and Close"
    private var lastError: String?
    private var spinTimer: Timer?
    private var spinAngle: CGFloat = 0
    private var aggregate: LightState = .gray

    override init() {
        super.init()
        let menu = NSMenu()
        menu.delegate = self // rebuilt on open so toggle states are always live
        item.menu = menu
        // Never observe the button's effectiveAppearance: setting `image`
        // makes AppKit redraw, which re-fires the observer (~90% CPU).
    }

    func update(sessions: [Session], error: String?) {
        self.sessions = sessions
        self.lastError = error
        aggregate = Aggregate.overall(sessions, hasError: error != nil)
        item.button?.toolTip = "Claude Label Bar"
        refreshButtonImage()
        // Spin the menu-bar gear only while the aggregate is running, so the
        // timer sleeps whenever nothing is working.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if aggregate == .yellow && !reduceMotion {
            startSpinner()
        } else {
            stopSpinner()
        }
    }

    private func refreshButtonImage() {
        item.button?.image = StatusIcon.image(for: aggregate, diameter: 17, margin: 1,
                                              markRotation: spinAngle, monochrome: IconStyle.monochrome)
    }

    private func startSpinner() {
        guard spinTimer == nil else { return }
        // Match the floating bar: 360° every 2 s → 180°/s. At 15 fps that is
        // 12° per tick.
        let timer = Timer(timeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.spinAngle = (self.spinAngle - 12).truncatingRemainder(dividingBy: 360)
            self.refreshButtonImage()
        }
        // .common so it keeps ticking while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        spinTimer = timer
    }

    private func stopSpinner() {
        spinTimer?.invalidate()
        spinTimer = nil
        if spinAngle != 0 { spinAngle = 0; refreshButtonImage() }
    }

    private func populate(_ menu: NSMenu, error: String?) {
        if let error {
            menu.addItem(disabledItem(error, indented: !sessions.isEmpty))
        } else if sessions.isEmpty {
            menu.addItem(disabledItem("No Claude sessions"))
        }
        // Advise when a session runs a Claude Code too old to report the
        // waiting state — without it, that session can never turn red.
        if sessions.contains(where: { !SupportedVersion.isSupported($0.version) }) {
            menu.addItem(disabledItem("⚠ Update Claude Code to ≥ \(SupportedVersion.minimum)",
                                      indented: !sessions.isEmpty))
            menu.addItem(disabledItem("    older sessions may not show “waiting”",
                                      indented: !sessions.isEmpty))
        }
        for (index, session) in sessions.enumerated() {
            let mi = NSMenuItem(title: session.displayName,
                                action: #selector(jumpItem(_:)), keyEquivalent: "")
            mi.attributedTitle = Self.rowTitle(session.menuRow())
            mi.target = self
            mi.tag = index
            // Image column, not the state column: highlighted state-column
            // images get template-tinted white, which would erase the colors.
            mi.image = StatusIcon.image(for: session.light, monochrome: IconStyle.monochrome)
            mi.toolTip = "\(session.cwd)\n\(session.derivedName)"
            menu.addItem(mi)

            // ⌥ turns the row into the same details submenu the bar's
            // right-click shows (ending in Close), keeping the two-line height
            // so the menu does not jump while the key is held.
            let details = SessionDetailsMenu(session: session) { [weak self] in
                self?.onCloseSession?($0)
            }
            detailMenus.append(details)
            let alt = NSMenuItem(title: session.displayName, action: nil, keyEquivalent: "")
            alt.attributedTitle = Self.rowTitle(MenuRow(
                title: session.displayName, subtitle: "Details and Close", age: ""))
            alt.image = mi.image
            alt.submenu = details.menu
            alt.isAlternate = true
            alt.keyEquivalentModifierMask = .option
            menu.addItem(alt)
        }
        if !sessions.isEmpty {
            menu.addItem(disabledItem(Self.optionHint, indented: true))
        }
        menu.addItem(.separator())

        let toggle = NSMenuItem(title: "Show strip", action: #selector(toggleBar), keyEquivalent: "")
        toggle.target = self
        toggle.image = isBarShown() ? Self.checkOnImage : Self.spacerImage
        menu.addItem(toggle)

        let expanded = NSMenuItem(title: "Always expanded", action: #selector(toggleExpanded), keyEquivalent: "")
        expanded.target = self
        expanded.image = isAlwaysExpanded() ? Self.checkOnImage : Self.spacerImage
        menu.addItem(expanded)

        let preview = NSMenuItem(title: "Show transcript preview on hover",
                                 action: #selector(toggleTranscriptPreview), keyEquivalent: "")
        preview.target = self
        preview.image = isTranscriptPreviewOn() ? Self.checkOnImage : Self.spacerImage
        menu.addItem(preview)

        let glow = NSMenuItem(title: "Highlight window after jump",
                              action: #selector(toggleFocusGlow), keyEquivalent: "")
        glow.target = self
        glow.image = FocusGlowController.isEnabled ? Self.checkOnImage : Self.spacerImage
        menu.addItem(glow)

        let size = NSMenuItem(title: "Strip size", action: nil, keyEquivalent: "")
        size.image = Self.spacerImage
        let sizeMenu = NSMenu()
        for preset in StripScale.Preset.allCases {
            let mi = NSMenuItem(title: preset.title, action: #selector(pickStripSize(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = preset.rawValue
            mi.state = stripSize() == preset ? .on : .off
            sizeMenu.addItem(mi)
        }
        size.submenu = sizeMenu
        menu.addItem(size)

        let hotkey = disabledItem("Hotkey: ⌃⌥Space pins the strip open", indented: true)
        menu.addItem(hotkey)

        let notifications = NSMenuItem(title: "Notifications", action: nil, keyEquivalent: "")
        notifications.image = Self.spacerImage
        let notifySub = NSMenu()
        let banners = NSMenuItem(title: "Banners", action: #selector(toggleBanners),
                                 keyEquivalent: "")
        banners.target = self
        banners.state = Notifier.bannersEnabled ? .on : .off
        notifySub.addItem(banners)
        let sounds = NSMenuItem(title: "Sounds", action: #selector(toggleSounds), keyEquivalent: "")
        sounds.target = self
        sounds.state = Notifier.soundsEnabled ? .on : .off
        notifySub.addItem(sounds)
        notifications.submenu = notifySub
        menu.addItem(notifications)

        let mono = NSMenuItem(title: "Monochrome Icons", action: #selector(toggleMonochrome),
                              keyEquivalent: "")
        mono.target = self
        mono.image = IconStyle.monochrome ? Self.checkOnImage : Self.spacerImage
        menu.addItem(mono)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        if Bundle.main.bundleIdentifier != nil {
            login.target = self
        } // else: left targetless -> disabled under `swift run` (no bundle)
        login.image = SMAppService.mainApp.status == .enabled
            ? Self.checkOnImage : Self.spacerImage
        menu.addItem(login)

        let about = NSMenuItem(title: "About",
                               action: #selector(showAbout), keyEquivalent: "")
        if Bundle.main.bundleIdentifier != nil {
            about.target = self
        } // else: no bundle, no version to show
        about.image = Self.spacerImage
        menu.addItem(about)

        // Custom action, not NSApplication.terminate(_:) — macOS 26 infers a
        // system icon for the standard quit selector, which forces an image
        // column onto the whole section and misaligns it. No key equivalent
        // either: the shortcut column pads the menu's right edge.
        let quit = NSMenuItem(title: "Quit",
                              action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        quit.image = Self.spacerImage
        menu.addItem(quit)
    }

    /// Bold system checkmark matching the status dots' visual weight, on the
    /// dots' 18 pt canvas so both sections' image columns align. Template →
    /// tints with the item (black/white, follows dark mode and highlight).
    private static let checkOnImage: NSImage? = {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        guard let symbol = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "on")?
            .withSymbolConfiguration(config) else { return nil }
        let side: CGFloat = 18 // = StatusIcon.image default diameter 14 + margin 2×2
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let s = symbol.size
            symbol.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2,
                                   width: s.width, height: s.height))
            return true
        }
        img.isTemplate = true
        return img
    }()

    /// Transparent placeholder: the image column indents per item, so
    /// imageless items need this to share a text edge with icon-bearing ones.
    private static let spacerImage = NSImage(size: NSSize(width: 18, height: 18),
                                             flipped: false) { _ in true }

    /// Points from the title's start to the right-aligned age column.
    private static let ageColumn: CGFloat = 340

    /// Medium-weight title with the age right-aligned on a tab stop, over a smaller
    /// secondary-colored subtitle. Dynamic colors follow highlight and dark mode.
    private static func rowTitle(_ row: MenuRow) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .right, location: ageColumn)]
        para.lineBreakMode = .byTruncatingTail
        let base = NSFont.menuFont(ofSize: 0)
        let small = NSFont.menuFont(ofSize: base.pointSize - 2)
        let out = NSMutableAttributedString(string: row.title, attributes: [
            .font: NSFont.systemFont(ofSize: base.pointSize, weight: .medium), .paragraphStyle: para])
        out.append(NSAttributedString(string: "\t" + row.age, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: small.pointSize, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]))
        out.append(NSAttributedString(string: "\n" + row.subtitle, attributes: [
            .font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]))
        return out
    }

    private func disabledItem(_ title: String, indented: Bool = false) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        mi.isEnabled = false
        if indented { mi.image = Self.spacerImage }
        return mi
    }

    @objc private func jumpItem(_ sender: NSMenuItem) {
        guard sessions.indices.contains(sender.tag) else { return }
        onJump?(sessions[sender.tag])
    }

    @objc private func toggleBar() { onToggleBar?() }

    @objc private func pickStripSize(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let p = StripScale.Preset(rawValue: raw) {
            onSetStripSize?(p)
        }
    }
    @objc private func toggleTranscriptPreview() { onToggleTranscriptPreview?() }

    @objc private func toggleFocusGlow() { FocusGlowController.isEnabled.toggle() }

    @objc private func toggleExpanded() { onToggleExpanded?() }

    @objc private func quitApp() { NSApp.terminate(nil) }

    @objc private func showAbout() {
        // LSUIElement apps have no Dock presence; activate or the panel
        // opens behind the frontmost app.
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func toggleBanners() { Notifier.bannersEnabled.toggle() }

    @objc private func toggleSounds() { Notifier.soundsEnabled.toggle() }

    @objc private func toggleMonochrome() {
        IconStyle.monochrome.toggle()
        refreshButtonImage() // tray icon restyles at once; menu rebuilds on open
    }

    @objc private func toggleLogin() {
        if SMAppService.mainApp.status == .enabled {
            try? SMAppService.mainApp.unregister()
        } else {
            try? SMAppService.mainApp.register()
        }
    }
}

extension StatusItemController: NSMenuDelegate {
    // Rebuild on every open so toggle checkmarks reflect the live state
    // immediately rather than lagging until the next poll.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        detailMenus = []
        populate(menu, error: lastError)
    }
}
