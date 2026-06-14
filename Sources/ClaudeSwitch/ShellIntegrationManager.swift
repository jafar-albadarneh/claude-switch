import AppKit
import ClaudeSwitchCore

/// App-side wrapper around the bundled `claude-switch` CLI. Both the menu
/// toggle and the "Show CLI Location" item route through here so there's a
/// single source of truth for "where does the CLI live" and "is the shell
/// hook currently installed."
@MainActor
enum ShellIntegrationManager {
    /// `/path/to/ClaudeSwitch.app/Contents/MacOS/claude-switch`, resolved
    /// relative to the running GUI binary. Falls back to `claude-switch`
    /// on PATH for `swift run` debug launches that aren't inside a bundle.
    static func bundledCLIPath() -> URL {
        if let exec = Bundle.main.executablePath {
            let bundled = URL(fileURLWithPath: exec)
                .deletingLastPathComponent()
                .appendingPathComponent("claude-switch")
            if FileManager.default.isExecutableFile(atPath: bundled.path) {
                return bundled
            }
        }
        return URL(fileURLWithPath: "/usr/bin/env")
    }

    /// True when shell integration is actually wired up: our marker block is
    /// present in a shellrc AND the `~/.local/bin/claude-switch` symlink the
    /// hook relies on resolves to a working CLI. A dangling symlink (e.g. after
    /// the app it pointed at was deleted) reads as false, so the toggle reflects
    /// reality instead of just "the snippet is in your rc file".
    static func isInstalled() -> Bool {
        guard markerPresent() else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return CLISymlink.resolvesToValidExecutable(home: home)
    }

    /// True when our marker block is present in any shellrc, regardless of
    /// whether the CLI symlink is healthy. Drives the launch self-heal: we only
    /// repair the symlink for users who actually enabled the hook.
    static func markerPresent() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for name in [".zshrc", ".bashrc", ".bash_profile"] {
            if ShellHookInstaller.isInstalled(
                rcFile: home.appendingPathComponent(name)) {
                return true
            }
        }
        return false
    }

    /// Re-point `~/.local/bin/claude-switch` at the current app's bundled CLI
    /// when the hook is installed. Makes shell integration survive the app
    /// moving or being reinstalled (e.g. brew uninstall of an old cask): the
    /// next launch silently repairs the symlink, so bindings keep firing
    /// without the user toggling anything. No-op for `swift run` debug launches
    /// (no real bundled CLI) and when the symlink is already correct.
    static func repairCLISymlinkIfNeeded() {
        guard markerPresent() else { return }
        let cli = bundledCLIPath()
        guard cli.lastPathComponent == "claude-switch" else { return }  // skip env fallback
        let home = FileManager.default.homeDirectoryForCurrentUser
        CLISymlink.repair(home: home, target: cli)
    }

    /// Synchronously runs the bundled CLI with the given args. Returns the
    /// combined stdout+stderr text (trimmed) and the subprocess exit code.
    /// Used by the menu's install/uninstall toggle.
    static func runCLI(_ subcommand: String, _ extra: [String] = []) -> (output: String, exitCode: Int32) {
        let cli = bundledCLIPath()
        let task = Process()
        if cli.lastPathComponent == "env" {
            task.executableURL = cli
            task.arguments = ["claude-switch", subcommand] + extra
        } else {
            task.executableURL = cli
            task.arguments = [subcommand] + extra
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = errPipe
        do {
            try task.run()
        } catch {
            return ("Failed to launch CLI: \(error)", -1)
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        let combined = ([stdout, stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })
            .joined(separator: "\n")
        return (combined, task.terminationStatus)
    }
}
