import Foundation

/// Writes a marker-delimited shell-hook snippet into a user's shellrc so a
/// later `cd` triggers `claude-switch ensure-for "$PWD"` and the active
/// account follows the directory. Marker block makes install idempotent
/// and uninstall surgical.
public enum ShellHookInstaller {
    public enum Shell: String, Equatable {
        case zsh
        case bash
    }

    public static let beginMarker = "# >>> Claude Switch >>>"
    public static let endMarker = "# <<< Claude Switch <<<"

    /// Resolve a `$SHELL` value (or anything else with a basename) to one of
    /// our supported shells. Returns nil for anything else; the install path
    /// is expected to surface that as a "manual snippet" alert.
    public static func detect(from shellPath: String?) -> Shell? {
        guard let raw = shellPath?.split(separator: "/").last.map(String.init),
              !raw.isEmpty else { return nil }
        return Shell(rawValue: raw)
    }

    public static func install(_ shell: Shell, rcFile: URL) throws {
        let existing = (try? String(contentsOf: rcFile, encoding: .utf8)) ?? ""
        let stripped = stripMarkerBlock(existing)
        let trimmedTail = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        var output = trimmedTail
        if !output.isEmpty { output.append("\n\n") }
        output.append(snippet(for: shell))
        output.append("\n")
        try ensureParent(of: rcFile)
        try output.write(to: rcFile, atomically: true, encoding: .utf8)
    }

    public static func uninstall(rcFile: URL) throws {
        guard let existing = try? String(contentsOf: rcFile, encoding: .utf8) else {
            return  // nothing to remove
        }
        let stripped = stripMarkerBlock(existing)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let final = stripped.isEmpty ? "" : stripped + "\n"
        try final.write(to: rcFile, atomically: true, encoding: .utf8)
    }

    public static func isInstalled(rcFile: URL) -> Bool {
        guard let content = try? String(contentsOf: rcFile, encoding: .utf8) else {
            return false
        }
        return content.contains(beginMarker)
    }

    // MARK: - Snippet bodies

    /// v2 (0.2.0+) snippet. `ensure-for` now emits shell code on stdout
    /// (`export CLAUDE_CONFIG_DIR=…` / `unset …`) that we `eval` to update
    /// the current shell's environment. stderr stays redirected to /dev/null
    /// so diagnostics don't pollute the prompt.
    public static func snippet(for shell: Shell) -> String {
        switch shell {
        case .zsh:
            return """
            \(beginMarker)
            if (( $+commands[claude-switch] )); then
                autoload -Uz add-zsh-hook
                _claude_switch_chpwd() {
                    eval "$(command claude-switch ensure-for "$PWD" 2>/dev/null)"
                }
                add-zsh-hook chpwd _claude_switch_chpwd
                _claude_switch_chpwd
            fi
            \(endMarker)
            """
        case .bash:
            return """
            \(beginMarker)
            if command -v claude-switch >/dev/null 2>&1; then
                _claude_switch_prompt() {
                    [[ "$PWD" != "${_CLAUDE_SWITCH_LAST_PWD:-}" ]] && {
                        _CLAUDE_SWITCH_LAST_PWD="$PWD"
                        eval "$(command claude-switch ensure-for "$PWD" 2>/dev/null)"
                    }
                }
                PROMPT_COMMAND="_claude_switch_prompt${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
            fi
            \(endMarker)
            """
        }
    }

    // MARK: - Private

    private static func stripMarkerBlock(_ content: String) -> String {
        var output: [String] = []
        var inBlock = false
        for raw in content.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed == beginMarker { inBlock = true; continue }
            if trimmed == endMarker {
                if inBlock { inBlock = false; continue }
            }
            if !inBlock { output.append(raw) }
        }
        return output.joined(separator: "\n")
    }

    private static func ensureParent(of url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
}
