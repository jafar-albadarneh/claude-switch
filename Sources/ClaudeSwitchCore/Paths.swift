import Foundation

/// Filesystem layout for Claude Switch, derived from a home directory.
///
/// The home directory is injectable so the engine can be exercised against a
/// temporary directory in tests without touching the real `~`.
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
    public func profileClaudeJSON(_ id: String) -> URL {
        profileDir(id).appendingPathComponent("claude.json")
    }
    public func profileDotClaude(_ id: String) -> URL {
        profileDir(id).appendingPathComponent("dot-claude")
    }
    public func profileMeta(_ id: String) -> URL {
        profileDir(id).appendingPathComponent("profile.json")
    }
}
