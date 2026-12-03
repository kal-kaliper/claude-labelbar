import Foundation
import ClaudeLightsCore

final class Poller {
    var onSnapshot: (([Session], String?) -> Void)?
    var onNewlyRed: (([Session]) -> Void)?
    var onNewlyDone: (([Session]) -> Void)?
    /// Injected by the app: bundle id of the frontmost terminal, else nil.
    var frontmostTerminalBundleID: () -> String? = { nil }

    private let queue = DispatchQueue(label: "local.claudelabelbar.poller")
    private var timer: DispatchSourceTimer?
    private var watcher: RegistryWatcher?
    private var previous: [String: LightState]?
    private var seen: Set<String> = []
    private var titles: [String: String] = [:]
    private var titleScanned: Set<String> = []

    /// Marks a session as looked-at (user jumped to it) and refreshes.
    func markSeen(_ id: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.seen.insert(id)
            self.poll()
        }
    }

    /// Hybrid scheduling: FSEvents on the registry directory delivers status
    /// changes near-instantly; the slow timer covers everything that has no
    /// file to watch (tmux visibility sampling, screen following, pid
    /// liveness, age text refresh).
    func start(interval: TimeInterval = 10.0) {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: interval)
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t

        watcher = RegistryWatcher(directory: SessionRegistry.defaultDir) { [weak self] in
            self?.poll()
        }
        watcher?.start(on: queue)
    }

    /// Keeps the sessionId → AI title cache fresh. First sight of a session
    /// scans a large tail of its transcript; afterwards only a small tail is
    /// checked (a title update appends a new ai-title line, so it is always
    /// near the end when it changes).
    private func refreshTitles(records: [AgentRecord], all: Set<String>) {
        for record in records where record.kind == "interactive" {
            guard let cwd = record.cwd, let id = record.sessionId else { continue }
            let url = TranscriptReader.transcriptURL(cwd: cwd, sessionId: id)
            let maxBytes = titleScanned.contains(id) ? 128 * 1024 : 8 * 1024 * 1024
            titleScanned.insert(id)
            if let title = TranscriptReader.aiTitle(fromJSONLines:
                TranscriptReader.tailLines(of: url, maxBytes: maxBytes)) {
                titles[id] = title
            }
        }
        titles = titles.filter { all.contains($0.key) }
        titleScanned.formIntersection(all)
    }

    /// tty of the frontmost tab/session of the frontmost terminal, via the
    /// in-process AppleScript runner. Only iTerm2 and Apple Terminal expose
    /// it; other terminals (incl. VS Code) return nil, so their sessions are
    /// never auto-marked seen, the conservative choice. Also nil when the
    /// runner is busy (e.g. mid-jump): the next poll tries again.
    private func focusedTerminalTTY(bundleID: String) -> String? {
        guard let terminal = AppleScriptRunner.Terminal(rawValue: bundleID),
              let out = AppleScriptRunner.shared.readIfIdle(.frontTTY, in: terminal)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !out.isEmpty else { return nil }
        return out
    }

    private func poll() {
        var error: String?
        if !FileManager.default.fileExists(atPath: SessionRegistry.defaultDir.path) {
            error = "Claude Code session registry not found (~/.claude/sessions)"
        }
        let records = SessionRegistry.load()

        let pids = records.compactMap {
            $0.kind == "interactive" || $0.kind == "bg" ? $0.pid : nil
        }
        var pidTtys: [Int: String] = [:]
        if !pids.isEmpty,
           let psOut = Shell.run(.ps, ["-o", "pid=,tty=", "-p",
                                             pids.map(String.init).joined(separator: ",")]) {
            pidTtys = TmuxMapper.parsePidTtys(psOut)
        }

        var panes: [TmuxPane] = []
        if let panesOut = Tmux.run(["list-panes", "-a", "-F", TmuxMapper.panesFormat]) {
            panes = TmuxMapper.parsePanes(panesOut)
        }

        // Visibility: the focused pane of the window shown by the client whose
        // terminal tab is frontmost. Matched by pane id, so grouped sessions
        // cannot confuse it. Used for seen-tracking (greens) and notification
        // silencing (reds). The terminal is asked (one AppleScript call) only
        // when a tmux client exists and a terminal is frontmost.
        var focusedPaneIds = Set<String>()
        if let clientsOut = Tmux.run(["list-clients", "-F", TmuxMapper.clientsFormat]) {
            let clients = TmuxMapper.parseClients(clientsOut)
            if !clients.isEmpty, let bundleID = frontmostTerminalBundleID() {
                focusedPaneIds = TmuxJump.focusedPaneIds(
                    focusedTTY: focusedTerminalTTY(bundleID: bundleID),
                    clients: clients, panes: panes)
            }
        }
        // Sessions with no transcript yet (still starting, nothing said).
        var newIds = Set<String>()
        for record in records where record.kind == "interactive" {
            guard let cwd = record.cwd, let id = record.sessionId else { continue }
            let url = TranscriptReader.transcriptURL(cwd: cwd, sessionId: id)
            if !FileManager.default.fileExists(atPath: url.path) { newIds.insert(id) }
        }

        // First pass merges twin records (bg + interactive) per sessionId,
        // so visibility and seen sampling use the merged truth.
        let base = SessionBuilder.build(records: records, pidTtys: pidTtys, panes: panes,
                                        newIds: newIds)
        let all = Set(base.map(\.id))
        let greens = Set(base.filter { $0.light == .green }.map(\.id))
        // On screen means the focused pane of the shown window: a split window
        // shows several panes at once, but only the focused one has been read.
        let visible = SeenTracker.focusedIds(sessions: base, focusedPaneIds: focusedPaneIds)
        seen = SeenTracker.update(seen: seen, greens: greens, visible: visible, all: all)
        refreshTitles(records: records, all: all)

        var sessions = SessionBuilder.build(records: records, pidTtys: pidTtys, panes: panes,
                                            seenIds: seen, titles: titles, visibleIds: visible,
                                            newIds: newIds)
        if !sessions.isEmpty,
           let psOut = Shell.run(.ps, ProcessTable.psArguments) {
            let procs = ProcessTable.parse(psOut)
            for i in sessions.indices {
                sessions[i].backgroundTasks = procs.claudeCommandCount(claudePid: sessions[i].pid)
            }
        }
        let newlyRed = TransitionDetector.newlyRed(previous: previous, current: sessions)
        let newlyDone = TransitionDetector.newlyDone(previous: previous, current: sessions)
        previous = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.light) })

        DispatchQueue.main.async { [weak self] in
            self?.onSnapshot?(sessions, error)
            if !newlyRed.isEmpty { self?.onNewlyRed?(newlyRed) }
            if !newlyDone.isEmpty { self?.onNewlyDone?(newlyDone) }
        }
    }
}
