import Foundation

/// Resolves an absolute path to the `claude` CLI for a GUI app launched from
/// Finder, where the inherited PATH is the minimal launchd default
/// (`/usr/bin:/bin:/usr/sbin:/sbin`) and does not include the user's shell PATH.
///
/// Two failure modes this guards against:
/// 1. The user's `claude` lives somewhere added to PATH only in their *shell*
///    config (e.g. `~/.local/bin` exported from `.zshrc`), so probing with a
///    hardcoded bash login shell misses it. We probe the user's real login
///    shell instead.
/// 2. Even when the shell probe fails, the binary is almost always in one of a
///    handful of well-known install locations, so we check those directly.
///
/// Returning `nil` (rather than a bare `"claude"`) lets callers surface a clear
/// "Claude CLI not found" message instead of a cryptic `script: claude: No such
/// file or directory` from a subprocess that can't resolve the bare name.
public enum ClaudeBinaryResolver {
    /// Ordered well-known absolute locations for the `claude` binary.
    public static func knownCandidates(home: String) -> [String] {
        [
            "\(home)/.local/bin/claude",     // native installer (current)
            "\(home)/.claude/local/claude",  // native installer (older)
            "/opt/homebrew/bin/claude",      // Homebrew, Apple Silicon
            "/usr/local/bin/claude",         // Homebrew / npm, Intel
            "\(home)/.bun/bin/claude",       // bun global
            "\(home)/.volta/bin/claude",     // volta shim
        ]
    }

    /// Resolve an absolute path to `claude`, or `nil` if it can't be located.
    ///
    /// - Parameters:
    ///   - home: the user's home directory.
    ///   - shellProbe: runs `command -v claude` under the user's login shell and
    ///     returns the trimmed stdout (or `nil` on failure). Only accepted when
    ///     it yields an absolute, executable path, so shell functions/aliases
    ///     that print a bare name don't slip through.
    ///   - isExecutable: true when the path exists and is an executable file.
    public static func resolve(
        home: String,
        shellProbe: () -> String?,
        isExecutable: (String) -> Bool
    ) -> String? {
        if let probed = shellProbe()?.trimmingCharacters(in: .whitespacesAndNewlines),
           probed.hasPrefix("/"),
           isExecutable(probed) {
            return probed
        }
        for candidate in knownCandidates(home: home) where isExecutable(candidate) {
            return candidate
        }
        return nil
    }
}
