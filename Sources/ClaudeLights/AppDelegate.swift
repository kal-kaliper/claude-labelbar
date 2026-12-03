import AppKit
import Carbon.HIToolbox
import ClaudeLightsCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = SessionStore()
    let poller = Poller()
    private let jumper = Jumper()
    private let focusGlow = FocusGlowController()
    private let closer = SessionCloser()
    private let notifier = Notifier()
    private let frontmostWatcher = FrontmostWatcher()
    private var statusController: StatusItemController!
    private var bar: NotchStrip!
    private var hotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusController = StatusItemController()
        bar = NotchStrip(store: store) { [weak self] session in
            self?.jump(to: session)
        }
        statusController.onJump = { [weak self] session in
            self?.jump(to: session)
        }
        statusController.onCloseSession = { [weak self] session in
            self?.confirmClose(session)
        }
        bar.onCloseSession = { [weak self] session in
            self?.confirmClose(session)
        }
        statusController.onToggleBar = { [weak self] in
            guard let self else { return }
            self.bar.toggleShown()
        }
        statusController.onToggleExpanded = { [weak self] in self?.bar.toggleAlwaysExpanded() }
        statusController.stripSize = { [weak self] in self?.bar.scale.preset ?? .medium }
        statusController.onSetStripSize = { [weak self] in self?.bar.setScale($0) }
        statusController.isBarShown = { [weak self] in self?.bar.isShown ?? true }
        statusController.isTranscriptPreviewOn = { [weak self] in self?.bar.transcriptPreviewEnabled ?? true }
        statusController.onToggleTranscriptPreview = { [weak self] in self?.bar.transcriptPreviewEnabled.toggle() }
        statusController.isAlwaysExpanded = { [weak self] in self?.bar.alwaysExpanded ?? false }
        // ⌃⌥Space (kVK_Space = 49): pin the strip open / release it. The menu
        // rebuilds on open, so its checkmarks are always live.
        hotKey = HotKey(keyCode: 49, modifiers: controlKey | optionKey) { [weak self] in
            self?.bar.toggleAlwaysExpanded()
        }

        notifier.setup()
        notifier.onJump = { [weak self] sessionId in
            guard let session = self?.store.sessions.first(where: { $0.id == sessionId }) else { return }
            self?.jump(to: session)
        }
        poller.frontmostTerminalBundleID = { [weak self] in
            self?.frontmostWatcher.frontmostTerminalBundleID
        }

        poller.onSnapshot = { [weak self] sessions, error in
            guard let self else { return }
            self.store.sessions = sessions
            self.store.errorText = error
            self.statusController.update(sessions: sessions, error: error)
            self.bar.refresh()
        }
        // Notifications carry the session label and its state only.
        poller.onNewlyRed = { [weak self] sessions in
            sessions.forEach { self?.notifier.notify($0) }
        }
        poller.onNewlyDone = { [weak self] sessions in
            sessions.forEach { self?.notifier.notifyDone($0) }
        }
        poller.start()
    }

    /// Both entry points (tray ⌥ row, bar right-click) land here.
    private func confirmClose(_ session: Session) {
        // LSUIElement app: activate or the alert opens behind the frontmost app.
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Close “\(session.displayName)”?"
        var body = [CloseTarget.for(session).description(for: session)]
        if session.light == .yellow { body.append("It is working right now.") }
        if session.backgroundTasks > 0 {
            let n = session.backgroundTasks
            body.append("The \(n) command\(n == 1 ? "" : "s") it started will be stopped too.")
        }
        alert.informativeText = body.joined(separator: "\n\n")
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let error = self.closer.close(session) else { return }
            DispatchQueue.main.async {
                self.notifier.notifyInfo(title: "Close Session", body: error)
            }
        }
    }

    /// Jumping to a session counts as looking at it.
    private func jump(to session: Session) {
        poller.markSeen(session.id)
        // The glow wears the session's pill hue (same assignment as the strip).
        let labels = store.sessions.map(\.stripLabel)
        let slots = PillPalette.assign(labels: labels)
        let hue = store.sessions.firstIndex(where: { $0.id == session.id }).map { PillPalette.hues[slots[$0]] }
        jumper.jump(to: session) { [weak self] bundle in
            guard FocusGlowController.isEnabled,
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
            else { return }
            self?.focusGlow.show(pid: app.processIdentifier, hue: hue)
        }
    }
}
