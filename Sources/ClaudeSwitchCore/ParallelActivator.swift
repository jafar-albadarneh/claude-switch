import Foundation

/// Pure shell-snippet generator. Given a decision about what should happen
/// for the current shell, render a string of shell code that the user's
/// shell hook can `eval`. The hook runs:
///
///   eval "$(claude-switch ensure-for "$PWD" 2>/dev/null)"
///
/// so anything we emit lands directly in the user's environment.
///
/// This namespace is intentionally side-effect-free and synchronous, which
/// makes it trivial to unit-test. The I/O (loading bindings, reading the
/// keychain, etc.) lives in `BindingsApplier`.
public enum ParallelActivator {
    /// Emits `export CLAUDE_CONFIG_DIR=...` so claude reads its credentials
    /// + state from the profile's `config/` directory. The credentials
    /// themselves live in `config/.credentials.json` (written by
    /// `BindingsApplier` before this snippet is emitted) rather than
    /// `CLAUDE_CODE_OAUTH_TOKEN`, because claude can refresh + rotate the
    /// file autonomously when the access token expires. Env-var auth is a
    /// one-shot static token and triggers a /reconnect browser flow once
    /// the access token expires (~hours).
    public static func exportSnippet(configDir: URL) -> String {
        let path = configDir.path
        return """
        export CLAUDE_CONFIG_DIR=\(shellQuote(path))
        unset CLAUDE_CODE_OAUTH_TOKEN

        """
    }

    /// Emits `unset` for both env vars. Safe to eval even when the vars
    /// were never set; shells treat `unset` of a missing var as a no-op.
    public static func unsetSnippet() -> String {
        """
        unset CLAUDE_CONFIG_DIR
        unset CLAUDE_CODE_OAUTH_TOKEN

        """
    }

    /// Emits a shell comment line. Used to surface "binding matched but
    /// profile is missing" / "token unavailable" diagnostics without
    /// breaking the eval (comments are valid shell, no side effects).
    public static func comment(_ message: String) -> String {
        // Strip newlines so a multiline message can't escape the comment.
        let oneLine = message.replacingOccurrences(of: "\n", with: " ")
        return "# claude-switch: \(oneLine)\n"
    }

    // MARK: - Shell quoting

    /// Wraps `s` in single quotes for shell-safe expansion. Embedded single
    /// quotes are encoded as `'\''` (close, escaped-quote, reopen) which both
    /// zsh and bash recognize.
    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
