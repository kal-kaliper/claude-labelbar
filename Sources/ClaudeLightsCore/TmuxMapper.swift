import Foundation

public struct TmuxClient: Equatable, Sendable {
    public let tty: String
    public let pid: Int
    public let sessionName: String
    /// `#{client_activity}`: epoch seconds of the last input (0 if unknown).
    public let activity: Int

    public init(tty: String, pid: Int, sessionName: String, activity: Int = 0) {
        self.tty = tty; self.pid = pid; self.sessionName = sessionName; self.activity = activity
    }
}

public struct TmuxPane: Equatable, Sendable {
    public let tty: String
    public let sessionName: String
    public let windowIndex: String
    public let paneId: String
    /// True when this pane is the active (focused) pane of its window.
    public let isActive: Bool
    /// Position of the pane within its window (`#{pane_index}`), for display.
    public let paneIndex: String?
    /// `#{window_id}` (`@N`): server-unique, shared by every session of a group.
    public let windowId: String
    /// `#{session_group}`; empty when the session is not grouped.
    public let sessionGroup: String
    /// True when the window is its session's current window.
    public let windowActive: Bool

    public init(tty: String, sessionName: String, windowIndex: String, paneId: String,
                isActive: Bool = false, paneIndex: String? = nil,
                windowId: String = "", sessionGroup: String = "", windowActive: Bool = false) {
        self.tty = tty; self.sessionName = sessionName
        self.windowIndex = windowIndex; self.paneId = paneId
        self.isActive = isActive; self.paneIndex = paneIndex
        self.windowId = windowId; self.sessionGroup = sessionGroup; self.windowActive = windowActive
    }
}

public enum TmuxMapper {
    /// Field separator for tmux `-F` output. NOT a tab: some tmux builds
    /// sanitize control chars (incl. tab) in format output to "_", which
    /// silently broke parsing. A printable multi-char token is left intact
    /// and never occurs in ttys, session names, window indices, or pane ids.
    public static let sep = "|CL|"

    private static func fields(_ line: Substring) -> [String] {
        line.components(separatedBy: sep)
    }

    /// Format string used with `tmux list-panes -a -F`. A grouped session
    /// lists each of its panes once per member session.
    public static let panesFormat = [
        "#{pane_tty}", "#{session_name}", "#{window_index}", "#{pane_id}", "#{pane_active}",
        "#{pane_index}", "#{window_id}", "#{session_group}", "#{window_active}",
    ].joined(separator: sep)

    public static func parsePanes(_ output: String) -> [TmuxPane] {
        output.split(separator: "\n").compactMap { line in
            let parts = fields(line)
            guard parts.count == 9, !parts[3].isEmpty else { return nil }
            return TmuxPane(tty: parts[0], sessionName: parts[1], windowIndex: parts[2],
                            paneId: parts[3], isActive: parts[4] == "1", paneIndex: parts[5],
                            windowId: parts[6], sessionGroup: parts[7], windowActive: parts[8] == "1")
        }
    }

    /// Parses `ps -o pid=,tty= -p <pids>`; ttys come back as e.g. "ttys001".
    public static func parsePidTtys(_ output: String) -> [Int: String] {
        var map: [Int: String] = [:]
        for line in output.split(separator: "\n") {
            let cols = line.split(separator: " ", omittingEmptySubsequences: true)
            guard cols.count >= 2, let pid = Int(cols[0]), cols[1] != "??" else { continue }
            map[pid] = "/dev/" + cols[1]
        }
        return map
    }

    public static let clientsFormat =
        ["#{client_tty}", "#{client_pid}", "#{client_session}", "#{client_activity}"]
        .joined(separator: sep)

    public static func parseClients(_ output: String) -> [TmuxClient] {
        output.split(separator: "\n").compactMap { line in
            let parts = fields(line)
            guard parts.count == 4, !parts[0].isEmpty, let pid = Int(parts[1]),
                  let activity = Int(parts[3]) else { return nil }
            return TmuxClient(tty: parts[0], pid: pid, sessionName: parts[2], activity: activity)
        }
    }

    public static func target(forPid pid: Int, pidTtys: [Int: String], panes: [TmuxPane]) -> TmuxPane? {
        guard let tty = pidTtys[pid] else { return nil }
        return panes.first { $0.tty == tty }
    }
}
