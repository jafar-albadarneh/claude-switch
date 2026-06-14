import Foundation

/// Manages the `~/.local/bin/claude-switch` symlink that puts the CLI on the
/// user's PATH so the shell hook (`(( $+commands[claude-switch] ))`) can find
/// it. The symlink points at whichever app binary last ran `install` — so if
/// that app is deleted (e.g. a brew cask uninstall) or moved, the symlink
/// dangles and the hook silently stops firing. `repair` re-points it at the
/// current binary; `resolvesToValidExecutable` reports whether the integration
/// is actually wired up (used to keep the toggle honest).
public enum CLISymlink {
    /// `~/.local/bin/claude-switch`.
    public static func url(home: URL) -> URL {
        home.appendingPathComponent(".local/bin/claude-switch")
    }

    /// Point the symlink at `target` (the running CLI binary). Idempotent:
    /// returns false when it already resolves to `target`, true when it
    /// created or re-pointed it. Best-effort — filesystem errors are swallowed
    /// so a launch-time self-heal never blocks startup.
    @discardableResult
    public static func repair(
        home: URL, target: URL, fileManager: FileManager = .default
    ) -> Bool {
        let link = url(home: home)
        let resolvedTarget = target.resolvingSymlinksInPath()
        if let dest = try? fileManager.destinationOfSymbolicLink(atPath: link.path),
           URL(fileURLWithPath: dest).resolvingSymlinksInPath().path == resolvedTarget.path {
            return false  // already correct
        }
        try? fileManager.createDirectory(
            at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fileManager.removeItem(at: link)
        do {
            try fileManager.createSymbolicLink(at: link, withDestinationURL: resolvedTarget)
            return true
        } catch {
            return false
        }
    }

    /// True when the symlink exists and resolves to a real, executable file —
    /// i.e. the shell hook will actually find a working CLI. A dangling symlink
    /// (deleted target) reads as false.
    public static func resolvesToValidExecutable(home: URL, fileManager: FileManager = .default) -> Bool {
        let link = url(home: home)
        guard let dest = try? fileManager.destinationOfSymbolicLink(atPath: link.path) else {
            return false
        }
        let resolved = dest.hasPrefix("/")
            ? URL(fileURLWithPath: dest)
            : link.deletingLastPathComponent().appendingPathComponent(dest)
        return fileManager.isExecutableFile(atPath: resolved.path)
    }
}
