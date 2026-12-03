import AppKit

/// In-process AppleScript for the terminal-focus and tab-close scripts.
///
/// Why not a spawned script process: each spawn costs ~170 ms before the script even
/// starts. A script compiled once in-process and called again takes ~10 ms.
///
/// Threading: NSAppleScript is not documented as thread-safe, so every
/// compile and execution happens on ONE dedicated thread (`runnerThread`),
/// never the main thread (a slow terminal would otherwise freeze the UI) and
/// never two threads at once. Callers either enqueue (`async`) or block their
/// own non-main thread for the result (`call`).
///
/// Every handler runs under `with timeout of 5 seconds`: a hung terminal would
/// otherwise hold the single runner thread for AppleScript's 2-minute default
/// (observed once with iTerm2 in testing).
///
/// The tty is passed as a handler parameter (a subroutine Apple Event), never
/// interpolated into script source.
final class AppleScriptRunner {
    static let shared = AppleScriptRunner()

    enum Terminal: String, CaseIterable {
        case appleTerminal = "com.apple.Terminal"
        case iTerm = "com.googlecode.iterm2"
    }

    enum Action: String {
        case focus = "focustty"
        case close = "closetty"
        case count = "countwindows"
        /// tty of the frontmost tab/session (read-only; the poller's check).
        case frontTTY = "fronttty"
        /// Opens a new window running the command passed as the argument.
        case newWindow = "newwindow"
    }

    // MARK: Scripts (handlers take one string parameter: a tty, or a shell command for newWindow)

    /// Terminal: one Apple Event fetches every tab's tty as a list of lists;
    /// indices are found in AppleScript; then one select per hit.
    private static let terminalSource = """
    on focusTTY(theTTY)
        with timeout of 5 seconds
        tell application "Terminal"
            set allTTYs to tty of tabs of windows
            repeat with i from 1 to count of allTTYs
                set row to item i of allTTYs
                repeat with j from 1 to count of row
                    if (item j of row) is theTTY then
                        set selected tab of window i to tab j of window i
                        set index of window i to 1
                        activate
                        return "ok"
                    end if
                end repeat
            end repeat
        end tell
        return "not found"
        end timeout
    end focusTTY

    on closeTTY(theTTY)
        with timeout of 5 seconds
        tell application "Terminal"
            set allTTYs to tty of tabs of windows
            repeat with i from 1 to count of allTTYs
                set row to item i of allTTYs
                repeat with j from 1 to count of row
                    if (item j of row) is theTTY then
                        if (count of row) is 1 then close window i
                        return "ok"
                    end if
                end repeat
            end repeat
        end tell
        return "not found"
        end timeout
    end closeTTY

    on newWindow(theCommand)
        with timeout of 5 seconds
        tell application "Terminal"
            do script theCommand
            activate
        end tell
        return "ok"
        end timeout
    end newWindow

    on frontTTY(ignored)
        with timeout of 5 seconds
            tell application "Terminal" to return tty of selected tab of front window
        end timeout
    end frontTTY

    on countWindows(ignored)
        with timeout of 5 seconds
        tell application "Terminal" to return (count of windows) as text
        end timeout
    end countWindows
    """

    private static let iTermSource = """
    on focusTTY(theTTY)
        with timeout of 5 seconds
        tell application "iTerm2"
            set allTTYs to tty of sessions of tabs of windows
            repeat with i from 1 to count of allTTYs
                set tabRows to item i of allTTYs
                repeat with j from 1 to count of tabRows
                    set row to item j of tabRows
                    repeat with k from 1 to count of row
                        if (item k of row) is theTTY then
                            select window i
                            select tab j of window i
                            select session k of tab j of window i
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return "not found"
        end timeout
    end focusTTY

    on closeTTY(theTTY)
        with timeout of 5 seconds
        tell application "iTerm2"
            set allTTYs to tty of sessions of tabs of windows
            repeat with i from 1 to count of allTTYs
                set tabRows to item i of allTTYs
                repeat with j from 1 to count of tabRows
                    set row to item j of tabRows
                    repeat with k from 1 to count of row
                        if (item k of row) is theTTY then
                            close session k of tab j of window i
                            return "ok"
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return "not found"
        end timeout
    end closeTTY

    on newWindow(theCommand)
        with timeout of 5 seconds
        tell application "iTerm2"
            create window with default profile command theCommand
            activate
        end tell
        return "ok"
        end timeout
    end newWindow

    on frontTTY(ignored)
        with timeout of 5 seconds
            tell application "iTerm2" to return tty of current session of current window
        end timeout
    end frontTTY

    on countWindows(ignored)
        with timeout of 5 seconds
        tell application "iTerm2" to return (count of windows) as text
        end timeout
    end countWindows
    """

    // MARK: Thread

    private let condition = NSCondition()
    private var jobs: [() -> Void] = []
    private var inFlight = false                            // guarded by `condition`
    private var scripts: [Terminal: NSAppleScript] = [:]   // touched only on the runner thread

    private init() {
        let thread = Thread { [weak self] in self?.loop() }
        thread.name = "ClaudeLabelBar.AppleScript"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func loop() {
        while true {
            condition.lock()
            while jobs.isEmpty { condition.wait() }
            let job = jobs.removeFirst()
            inFlight = true
            condition.unlock()
            job()
            condition.lock()
            inFlight = false
            condition.unlock()
        }
    }

    /// `urgent` jobs (user-initiated jump/close) go ahead of anything queued.
    private func enqueue(urgent: Bool, _ job: @escaping () -> Void) {
        condition.lock()
        if urgent { jobs.insert(job, at: 0) } else { jobs.append(job) }
        condition.signal()
        condition.unlock()
    }

    // MARK: API

    static func isRunning(_ terminal: Terminal) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: terminal.rawValue).isEmpty
    }

    /// Fire and forget; `completion` runs on the runner thread with the
    /// script's text result, or nil on any failure.
    func async(_ action: Action, in terminal: Terminal, argument: String = "", urgent: Bool = false,
               completion: ((String?) -> Void)? = nil) {
        enqueue(urgent: urgent) { [self] in
            completion?(execute(action, in: terminal, argument: argument))
        }
    }

    /// User-initiated jump/close step: jumps the queue, blocks the CALLING
    /// thread (never main). True when the script answered "ok".
    func call(_ action: Action, in terminal: Terminal, argument: String = "") -> Bool {
        let done = DispatchSemaphore(value: 0)
        var result: String?
        async(action, in: terminal, argument: argument, urgent: true) { result = $0; done.signal() }
        done.wait()
        return result == "ok"
    }

    /// Background read for the poller. Returns nil immediately when the runner
    /// is busy or has work queued, so a poll never waits behind (or delays) a
    /// jump; the caller treats nil as "unknown" and retries next poll.
    func readIfIdle(_ action: Action, in terminal: Terminal) -> String? {
        condition.lock()
        let busy = inFlight || !jobs.isEmpty
        condition.unlock()
        if busy { return nil }
        let done = DispatchSemaphore(value: 0)
        var result: String?
        async(action, in: terminal) { result = $0; done.signal() }
        done.wait()
        return result
    }

    /// Compiles both scripts and does one cheap read per running terminal, so
    /// the first real jump does not pay compile or Automation-handshake cost.
    func warmUp() {
        for terminal in Terminal.allCases where Self.isRunning(terminal) {
            async(.count, in: terminal)
        }
    }

    // MARK: Runner-thread internals

    private func script(for terminal: Terminal) -> NSAppleScript? {
        if let cached = scripts[terminal] { return cached }
        let source = terminal == .appleTerminal ? Self.terminalSource : Self.iTermSource
        guard let compiled = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        guard compiled.compileAndReturnError(&error) else { return nil }
        scripts[terminal] = compiled
        return compiled
    }

    /// AppleScript's subroutine-call event ('ascr'/'psbr', name in 'snam',
    /// arguments in the direct object); the Carbon constants are not exposed.
    private static func fourCC(_ s: String) -> FourCharCode {
        s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }

    /// Text result of the handler, or nil on failure / terminal not running.
    private func execute(_ action: Action, in terminal: Terminal, argument: String) -> String? {
        // Never launch a terminal just to look for a tab (Terminal's `do script`
        // may launch it: that is the point of a new window).
        guard action == .newWindow && terminal == .appleTerminal || Self.isRunning(terminal), let script = script(for: terminal) else { return nil }
        let params = NSAppleEventDescriptor.list()
        params.insert(NSAppleEventDescriptor(string: argument), at: 1)
        let call = NSAppleEventDescriptor(
            eventClass: Self.fourCC("ascr"),
            eventID: Self.fourCC("psbr"),
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: getpid()),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        call.setParam(NSAppleEventDescriptor(string: action.rawValue), forKeyword: Self.fourCC("snam"))
        call.setParam(params, forKeyword: Self.fourCC("----"))
        var error: NSDictionary?
        let result = script.executeAppleEvent(call, error: &error)
        if error != nil { return nil }
        return result.stringValue
    }
}
