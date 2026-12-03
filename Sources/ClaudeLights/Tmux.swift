import Foundation

/// Runs tmux commands, locating the server socket explicitly.
///
/// Without `-S`, tmux looks in `$TMUX_TMPDIR`, else `/tmp` (never `$TMPDIR`).
/// A user's shell may set a custom `TMUX_TMPDIR` that a Finder-launched app
/// does not inherit, so the server would not be found and every command came
/// back empty — which broke jumping to tmux sessions. Hence the explicit
/// `-S` scan below.
enum Tmux {
    static let path = BinaryLocator.locateTmux()

    static var available: Bool { path != nil }

    /// `-S <socket>` for the running default server, or [] if the default
    /// location already works. Recomputed each call so a server that starts
    /// after launch is picked up.
    private static func socketArgs() -> [String] {
        let uid = getuid()
        var dirs: [String] = []
        let env = ProcessInfo.processInfo.environment
        if let t = env["TMUX_TMPDIR"], !t.isEmpty { dirs.append(t) }
        if let t = env["TMPDIR"], !t.isEmpty { dirs.append(t) }
        dirs.append("/tmp")
        for dir in dirs {
            let socket = (dir as NSString).appendingPathComponent("tmux-\(uid)/default")
            if FileManager.default.fileExists(atPath: socket) { return ["-S", socket] }
        }
        return []
    }

    @discardableResult
    static func run(_ args: [String]) -> String? {
        guard let path else { return nil }
        return Shell.run(.tmux(path: path), socketArgs() + args)
    }
}
