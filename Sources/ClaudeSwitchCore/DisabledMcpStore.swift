import Foundation

/// Per-profile sidecar holding user-scope MCP server definitions that were
/// toggled off. Claude Code has no native disable flag for user servers, so a
/// toggle-off removes the definition from `.claude.json` `mcpServers` and
/// stashes it verbatim here; a toggle-on restores it.
///
/// File: `~/.claude-switch/profiles/<id>/disabled-mcp.json`
/// Shape: `{ "version": 1, "mcpServers": { "<name>": { ...raw def... } } }`
///
/// The stashed definitions are foreign JSON (arbitrary keys), so this uses
/// `JSONFileEditor` rather than a `Codable` model — a typed model would drop
/// unknown server-config keys on restore.
public final class DisabledMcpStore {
    private let paths: Paths
    private let fileManager: FileManager

    public init(paths: Paths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    /// All stashed definitions for a profile, keyed by server name. Tolerant: a
    /// missing or malformed file reads as empty rather than throwing.
    public func load(profileID: String) -> [String: [String: Any]] {
        let url = paths.profileDisabledMcp(profileID)
        guard let root = try? JSONFileEditor.readObject(at: url, fileManager: fileManager),
              let servers = root["mcpServers"] as? [String: Any] else {
            return [:]
        }
        var result: [String: [String: Any]] = [:]
        for (name, value) in servers {
            if let def = value as? [String: Any] { result[name] = def }
        }
        return result
    }

    /// Stash a server definition under its name (overwrites any prior stash for
    /// that name).
    public func stash(name: String, definition: [String: Any], profileID: String) throws {
        let url = paths.profileDisabledMcp(profileID)
        try JSONFileEditor.modifyObject(at: url, createIfMissing: true, fileManager: fileManager) { obj in
            obj["version"] = 1
            var servers = obj["mcpServers"] as? [String: Any] ?? [:]
            servers[name] = definition
            obj["mcpServers"] = servers
        }
    }

    /// Remove a stash entry and return the definition that was there, if any.
    @discardableResult
    public func removeStash(name: String, profileID: String) throws -> [String: Any]? {
        let url = paths.profileDisabledMcp(profileID)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let existing = load(profileID: profileID)[name]
        try JSONFileEditor.modifyObject(at: url, fileManager: fileManager) { obj in
            var servers = obj["mcpServers"] as? [String: Any] ?? [:]
            servers.removeValue(forKey: name)
            obj["mcpServers"] = servers
        }
        return existing
    }
}
