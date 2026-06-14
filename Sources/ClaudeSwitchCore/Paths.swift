import Foundation

/// Filesystem layout for Claude Switch, derived from a home directory.
///
/// The home directory is injectable so the engine can be exercised against a
/// temporary directory in tests without touching the real `~`.
///
/// ## v2 layout (0.2.0+)
///
/// Each profile lives under `~/.claude-switch/profiles/<id>/`:
///
///   profile.json          (UI metadata)
///   config/               (CLAUDE_CONFIG_DIR points here in parallel mode)
///     .claude.json        (this profile's snapshot of ~/.claude.json)
///     .claude/            (this profile's ~/.claude tree)
///
/// `profileClaudeJSON(_:)` and `profileDotClaude(_:)` return the v2 paths.
/// `legacy*` variants return the v1 layout (`claude.json` and `dot-claude`
/// at the profile root) and exist only for the one-time v1->v2 migration.
public struct Paths {
    public let home: URL

    public init(home: URL) {
        self.home = home
    }

    // Live locations that Claude Code itself reads.
    public var liveClaudeJSON: URL { home.appendingPathComponent(".claude.json") }
    public var liveClaudeDir: URL { home.appendingPathComponent(".claude") }

    // Claude Switch's own storage.
    public var switchRoot: URL { home.appendingPathComponent(".claude-switch") }
    public var profilesDir: URL { switchRoot.appendingPathComponent("profiles") }
    public var stateFile: URL { switchRoot.appendingPathComponent("state.json") }
    public var backupsDir: URL { switchRoot.appendingPathComponent("backups") }
    public var bindingsFile: URL { switchRoot.appendingPathComponent("bindings.json") }

    // Per-profile storage.
    public func profileDir(_ id: String) -> URL {
        profilesDir.appendingPathComponent(id)
    }
    public func profileMeta(_ id: String) -> URL {
        profileDir(id).appendingPathComponent("profile.json")
    }

    /// Directory pointed at by `CLAUDE_CONFIG_DIR` when this profile is active
    /// in parallel-binding mode. Contains `.claude.json` + `.claude/`.
    public func profileConfigDir(_ id: String) -> URL {
        profileDir(id).appendingPathComponent("config")
    }
    /// This profile's saved `.claude.json`. v2 layout: `config/.claude.json`.
    public func profileClaudeJSON(_ id: String) -> URL {
        profileConfigDir(id).appendingPathComponent(".claude.json")
    }
    /// This profile's saved `.claude` tree. v2 layout: `config/.claude/`.
    public func profileDotClaude(_ id: String) -> URL {
        profileConfigDir(id).appendingPathComponent(".claude")
    }
    /// This profile's `settings.json` (holds `enabledPlugins`, `skillOverrides`).
    /// For the active profile, `~/.claude` symlinks here, so this is the same
    /// inode Claude Code reads — no live-vs-snapshot routing is needed.
    public func profileSettingsJSON(_ id: String) -> URL {
        profileDotClaude(id).appendingPathComponent("settings.json")
    }
    /// This profile's `~/.claude/skills/` directory (personal skills).
    public func profileSkillsDir(_ id: String) -> URL {
        profileDotClaude(id).appendingPathComponent("skills")
    }
    /// This profile's plugin inventory written by Claude Code's plugin manager.
    public func profileInstalledPluginsJSON(_ id: String) -> URL {
        profileDotClaude(id).appendingPathComponent("plugins")
            .appendingPathComponent("installed_plugins.json")
    }

    /// Claude Switch's sidecar holding user-scope MCP server definitions that
    /// were toggled off (Claude Code has no native disable flag, so we stash
    /// the removed definition here and restore it on re-enable).
    public func profileDisabledMcp(_ id: String) -> URL {
        profileDir(id).appendingPathComponent("disabled-mcp.json")
    }

    // --- Legacy v1 paths, used only by the v1->v2 migration ---
    /// v1 location of `claude.json` (before the `config/` restructure).
    public func legacyProfileClaudeJSON(_ id: String) -> URL {
        profileDir(id).appendingPathComponent("claude.json")
    }
    /// v1 location of the `dot-claude/` tree (before the `config/` restructure).
    public func legacyProfileDotClaude(_ id: String) -> URL {
        profileDir(id).appendingPathComponent("dot-claude")
    }
}
