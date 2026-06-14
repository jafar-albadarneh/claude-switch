import Foundation

/// Resolves which on-disk files a given profile's Claude config lives in.
///
/// `.claude.json` is always at `config/.claude.json` (and a live copy at
/// `~/.claude.json` while the profile is active, which `SwitchEngine.flush`
/// reconciles). So `.claude.json` edits route to the live copy when active,
/// the snapshot otherwise.
///
/// `settings.json` / `skills/` / `plugins/` are trickier because claude-switch
/// activates a profile two different ways, and Claude Code writes to a
/// different directory in each:
///   - Active/default account: `~/.claude` is a symlink into `config/.claude/`
///     (SwitchEngine.repointLiveClaudeDir), so its tree is `config/.claude/`.
///   - Parallel-bound account: the shell hook exports `CLAUDE_CONFIG_DIR=config`
///     (ParallelActivator), so Claude treats `config/` itself as the home and
///     writes `config/settings.json`, `config/skills/`, `config/plugins/`.
/// `claudeHomeDir` picks the directory that actually holds this profile's Claude
/// install so reads and toggles land where Claude looks.
struct ClaudeConfigRouter {
    let paths: Paths
    let store: ProfileStore
    var fileManager: FileManager = .default

    /// The `.claude.json` to read/write for this profile.
    func claudeJSONURL(profileID: String) throws -> URL {
        if try store.activeProfileID() == profileID {
            return paths.liveClaudeJSON
        }
        return paths.profileClaudeJSON(profileID)
    }

    /// The directory that holds this profile's `settings.json` / `skills/` /
    /// `plugins/`. Active profile → `config/.claude/` (the `~/.claude` symlink
    /// target). Inactive → whichever of `config/.claude/` or `config/` root
    /// actually contains a Claude install, defaulting to `config/` root (the
    /// `CLAUDE_CONFIG_DIR` target used for accounts added via parallel binding).
    func claudeHomeDir(profileID: String) throws -> URL {
        let dotClaude = paths.profileDotClaude(profileID)   // config/.claude
        if try store.activeProfileID() == profileID {
            return dotClaude
        }
        let configRoot = paths.profileConfigDir(profileID)  // config
        if looksLikeClaudeHome(dotClaude) { return dotClaude }
        if looksLikeClaudeHome(configRoot) { return configRoot }
        return configRoot
    }

    func settingsJSONURL(profileID: String) throws -> URL {
        try claudeHomeDir(profileID: profileID).appendingPathComponent("settings.json")
    }

    func skillsDir(profileID: String) throws -> URL {
        try claudeHomeDir(profileID: profileID).appendingPathComponent("skills")
    }

    func pluginsInventoryURL(profileID: String) throws -> URL {
        try claudeHomeDir(profileID: profileID)
            .appendingPathComponent("plugins")
            .appendingPathComponent("installed_plugins.json")
    }

    /// True when edits to this profile's `.claude.json` land on the live file
    /// Claude Code may have open — the case where a running session matters.
    func isActive(profileID: String) throws -> Bool {
        try store.activeProfileID() == profileID
    }

    /// A directory looks like a Claude home if it holds any of the canonical
    /// install markers.
    private func looksLikeClaudeHome(_ dir: URL) -> Bool {
        for child in ["settings.json", "skills", "plugins"] {
            if fileManager.fileExists(atPath: dir.appendingPathComponent(child).path) {
                return true
            }
        }
        return false
    }
}
