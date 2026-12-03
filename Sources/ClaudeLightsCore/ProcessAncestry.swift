import Foundation

/// pid -> parent pid, from `ps -ax -o pid=,ppid=`. Used to find the GUI app
/// that hosts a tmux client (the first regular app among its ancestors).
public struct ProcessAncestry: Sendable {
    public static let psArguments = ["-ax", "-o", "pid=,ppid="]

    private let parents: [Int: Int]

    public init(parents: [Int: Int]) { self.parents = parents }

    public static func parse(_ output: String) -> ProcessAncestry {
        var map: [Int: Int] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, let pid = Int(parts[0]), let ppid = Int(parts[1]) else { continue }
            map[pid] = ppid
        }
        return ProcessAncestry(parents: map)
    }

    /// `pid` followed by its ancestors, nearest first, stopping before
    /// launchd (pid 1), at an unknown pid, or at a cycle.
    public func chain(from pid: Int, limit: Int = 20) -> [Int] {
        var out: [Int] = []
        var seen = Set<Int>()
        var current = pid
        while current > 1, out.count < limit, seen.insert(current).inserted {
            out.append(current)
            guard let next = parents[current] else { break }
            current = next
        }
        return out
    }
}
