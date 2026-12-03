import Foundation

/// The only place in the app that launches a subprocess. Callers name one of
/// the allowed executables; there is no way to pass an arbitrary path.
enum Executable {
    case ps
    /// tmux, at a path from `BinaryLocator` (fixed candidate locations only).
    case tmux(path: String)

    var path: String {
        switch self {
        case .ps: return "/bin/ps"
        case .tmux(let path): return path
        }
    }
}

enum Shell {
    /// Runs an allowed executable and returns stdout, or nil on any failure.
    @discardableResult
    static func run(_ executable: Executable, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable.path)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

enum BinaryLocator {
    /// Fixed install locations only. No PATH lookup and no login shell, so no
    /// shell startup file is ever run.
    private static let tmuxCandidates = [
        "/opt/homebrew/bin/tmux",
        "/usr/local/bin/tmux",
        "/usr/bin/tmux",
    ]

    static func locateTmux() -> String? {
        tmuxCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
