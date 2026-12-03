import AppKit
import ClaudeLightsCore

/// Brings a session's terminal tab to the front.
///
/// `jump(to:)` returns immediately: all work (tmux, `ps`, AppleScript) runs on
/// `work`, a serial queue, and the AppleScript itself on AppleScriptRunner's
/// dedicated thread. The terminal app is activated as soon as its bundle is
/// known, in parallel with the tab selection, so it comes forward at once.
final class Jumper {
    private let work = DispatchQueue(label: "ClaudeLabelBar.Jumper", qos: .userInitiated)
    /// tty -> bundle id of the GUI app hosting it. Only touched on `work`.
    private var hostCache: [String: String] = [:]
    private var lastTerminal: AppleScriptRunner.Terminal?

    /// `completion` runs on the main queue with the terminal's bundle id when
    /// the focus script answered ok or a new window was opened (never for the
    /// activate-only fallbacks).
    func jump(to session: Session, completion: ((String) -> Void)? = nil) {
        work.async { [self] in
            if let bundle = perform(session), let completion {
                DispatchQueue.main.async { completion(bundle) }
            }
        }
    }

    init() {
        // Compile the focus scripts and prime Automation before the first
        // click (only for terminals that are running).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { AppleScriptRunner.shared.warmUp() }
    }

    // MARK: Work (runs on `work`)

    /// Returns the bundle id of the terminal that was focused or given a new
    /// window, or nil when only a fallback activation happened.
    private func perform(_ session: Session) -> String? {
        guard Tmux.available, session.tmuxSession != nil || session.tmuxPane != nil else {
            // Not in tmux: claude runs directly in a terminal tab, so its own
            // tty is that tab's tty — focus it the same tty-matching way.
            if let tty = session.tty, let bundle = focus(tty: tty, pid: session.pid).scripted { return bundle }
            activateFallback()
            return nil
        }
        // One query each for clients and panes. Targets are tmux's stable
        // ids (%pane, @window), never names; a grouped session lists the
        // same pane once per member session.
        let clients = TmuxMapper.parseClients(
            Tmux.run(["list-clients", "-F", TmuxMapper.clientsFormat]) ?? "")
        let panes = TmuxMapper.parsePanes(
            Tmux.run(["list-panes", "-a", "-F", TmuxMapper.panesFormat]) ?? "")
        switch TmuxJump.plan(paneId: session.tmuxPane, fallbackSession: session.tmuxSession,
                             fallbackWindowIndex: session.tmuxWindow, clients: clients, panes: panes) {
        case .gone:
            activateFallback()
            return nil
        case .focusClient(let client, let windowTarget, let paneId):
            // The client's own session prefix picks the right grouped view.
            Tmux.run(["select-window", "-t", windowTarget])
            Tmux.run(["select-pane", "-t", paneId])
            let result = focus(tty: client.tty, pid: client.pid)
            if !result.handled { activateFallback() }
            return result.scripted
        case .attachNew(let tmuxSession, let windowId, let paneId):
            // Nobody shows this window (terminal closed, not yet re-attached):
            // never hijack another client; open a fresh terminal window.
            Tmux.run(["select-window", "-t", "\(tmuxSession):\(windowId)"])
            Tmux.run(["select-pane", "-t", paneId])
            return openNewWindow(session: tmuxSession, windowId: windowId, paneId: paneId, otherClients: clients)
        }
    }

    private func openNewWindow(session: String, windowId: String, paneId: String,
                               otherClients: [TmuxClient]) -> String? {
        guard let tmuxPath = Tmux.path else { return nil }
        let command = TmuxJump.attachCommand(tmuxPath: tmuxPath, session: session,
                                             windowId: windowId, paneId: paneId)
        // Same terminal as the other clients if any, else the last one we
        // used, else a running one, else Terminal.
        var terminal: AppleScriptRunner.Terminal?
        if let other = otherClients.first, let id = hostBundleId(tty: other.tty, pid: other.pid) {
            terminal = AppleScriptRunner.Terminal(rawValue: id)
        }
        terminal = terminal ?? lastTerminal
            ?? AppleScriptRunner.Terminal.allCases.first(where: AppleScriptRunner.isRunning)
            ?? .appleTerminal
        if let terminal, AppleScriptRunner.shared.call(.newWindow, in: terminal, argument: command) {
            lastTerminal = terminal
            return terminal.rawValue
        }
        activateFallback()
        return nil
    }

    /// Activates the host app right away, then selects the tab by tty with
    /// the host's script first, the other terminal only if not found.
    /// `scripted` is the terminal's bundle id when the script found the tab;
    /// `handled` is also true when the host app (even an unscriptable one)
    /// was at least brought forward.
    private func focus(tty: String, pid: Int) -> (handled: Bool, scripted: String?) {
        let key = "\(pid):\(tty)"
        let hostBundle = hostBundleId(tty: tty, pid: pid)
        var activated = false
        if let hostBundle,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: hostBundle).first {
            activate(app)
            activated = true
        }
        let known = hostBundle.flatMap(AppleScriptRunner.Terminal.init(rawValue:))
        let order = (known.map { [$0] } ?? [])
            + AppleScriptRunner.Terminal.allCases.filter { $0 != known }
        for terminal in order where AppleScriptRunner.shared.call(.focus, in: terminal, argument: tty) {
            if hostCache.count > 64 { hostCache.removeAll() }
            hostCache[key] = terminal.rawValue
            lastTerminal = terminal
            return (true, terminal.rawValue)
        }
        return (activated, nil)
    }

    private func hostBundleId(tty: String, pid: Int) -> String? {
        // Keyed by client pid AND tty: a re-attached client has a new pid, and
        // a tty number can be reused by a different terminal.
        let key = "\(pid):\(tty)"
        if let cached = hostCache[key],
           !NSRunningApplication.runningApplications(withBundleIdentifier: cached).isEmpty {
            return cached
        }
        hostCache[key] = nil
        guard let app = hostApp(forPid: pid), let id = app.bundleIdentifier else { return nil }
        hostCache[key] = id
        return id
    }

    /// First regular GUI app among the process's ancestors (one `ps` call).
    private func hostApp(forPid pid: Int) -> NSRunningApplication? {
        guard let out = Shell.run(.ps, ProcessAncestry.psArguments) else { return nil }
        for ancestor in ProcessAncestry.parse(out).chain(from: pid) {
            if let app = NSRunningApplication(processIdentifier: pid_t(ancestor)),
               app.activationPolicy == .regular {
                return app
            }
        }
        return nil
    }

    private func activate(_ app: NSRunningApplication) {
        DispatchQueue.main.async { app.activate(options: [.activateIgnoringOtherApps]) }
    }

    private func activateFallback() {
        for name in FrontmostWatcher.knownTerminals {
            if let app = NSWorkspace.shared.runningApplications
                .first(where: { $0.localizedName == name }) {
                activate(app)
                return
            }
        }
    }
}
