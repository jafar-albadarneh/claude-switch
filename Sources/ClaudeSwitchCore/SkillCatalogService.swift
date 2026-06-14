import Foundation

public enum SkillCatalogError: Error, Equatable {
    /// Only personal skills (`~/.claude/skills`) can be deleted; plugin skills
    /// are managed by their plugin and project skills live in the repo.
    case notDeletable(name: String)
}

extension SkillCatalogError: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .notDeletable(name):
            return "\"\(name)\" can't be deleted here. Plugin skills are managed by their plugin; project skills live in the repo."
        }
    }
}

/// Discovers and toggles plugins and skills for a profile.
///
/// Plugin enablement lives in the account's `settings.json` `enabledPlugins`
/// (`"name@marketplace": bool`); individual skills in `skillOverrides`
/// (`"name": "off"` disables, absent/other = on). Both files are read/written
/// through the profile path — for the active profile the `~/.claude` symlink
/// makes that the same inode Claude Code reads, so no live-vs-snapshot routing
/// is needed.
///
/// Plugin code is discovered from the profile's `installed_plugins.json`. The
/// `installPath` recorded there points through the live `~/.claude` symlink at
/// the *active* profile's tree, so it is rebased onto the target profile's
/// `config/.claude` before use.
///
/// `Sendable`: immutable `let` dependencies and pure disk read-modify-write only
/// (see `McpConfigService`).
public final class SkillCatalogService: @unchecked Sendable {
    private let paths: Paths
    private let store: ProfileStore
    private let router: ClaudeConfigRouter
    private let fileManager: FileManager
    private let logger: ((String) -> Void)?

    public init(
        paths: Paths,
        store: ProfileStore,
        fileManager: FileManager = .default,
        logger: ((String) -> Void)? = nil
    ) {
        self.paths = paths
        self.store = store
        self.router = ClaudeConfigRouter(paths: paths, store: store, fileManager: fileManager)
        self.fileManager = fileManager
        self.logger = logger
    }

    // MARK: - Discovery

    /// Installed plugins for a profile, with enablement from `enabledPlugins`
    /// and skill names discovered under each plugin's rebased install path.
    public func plugins(profileID: String) throws -> [PluginEntry] {
        let inventory = readDict(try router.pluginsInventoryURL(profileID: profileID))
        guard let pluginsMap = inventory["plugins"] as? [String: Any] else { return [] }
        let enabledMap = (readDict(try router.settingsJSONURL(profileID: profileID))["enabledPlugins"] as? [String: Any]) ?? [:]

        var result: [PluginEntry] = []
        for (pluginID, value) in pluginsMap {
            // Each plugin maps to an array of install records; pick the
            // user-scoped, highest-version one whose rebased path exists.
            guard let records = value as? [[String: Any]] else { continue }
            let chosen = bestRecord(records, profileID: profileID)
            let (name, marketplace) = PluginEntry.splitID(pluginID)
            let isEnabled = (enabledMap[pluginID] as? Bool) ?? false
            let rebased = chosen.flatMap { rebasedInstallPath($0["installPath"] as? String, profileID: profileID) }
            let skillNames = rebased.map { discoverSkillNames(in: $0) } ?? []
            let comps = rebased.map { detectComponents(in: $0) }
                ?? (mcp: false, commands: false, agents: false, hooks: false)
            result.append(PluginEntry(
                id: pluginID, name: name, marketplace: marketplace,
                version: chosen?["version"] as? String, isEnabled: isEnabled,
                installPath: rebased?.path, skillNames: skillNames,
                providesMcp: comps.mcp, providesCommands: comps.commands,
                providesAgents: comps.agents, providesHooks: comps.hooks))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// All skills for a profile, grouped implicitly by `source`: personal
    /// (`~/.claude/skills`), each enabled-or-not plugin's skills, and project
    /// skills (`<projectPath>/.claude/skills`) when a project is given. Skill
    /// `isEnabled` reflects `skillOverrides`.
    public func skills(profileID: String, projectPath: String? = nil) throws -> [SkillEntry] {
        let overrides = (readDict(try router.settingsJSONURL(profileID: profileID))["skillOverrides"] as? [String: Any]) ?? [:]
        func enabled(_ key: String) -> Bool { (overrides[key] as? String) != "off" }

        var entries: [SkillEntry] = []

        // Build a SkillEntry for `source`+`name`, then fill in enablement from
        // the entry's own `overrideKey` (the single source of truth).
        func make(_ name: String, _ source: SkillSource, _ summary: String?) -> SkillEntry {
            var entry = SkillEntry(name: name, source: source, summary: summary, isEnabled: true)
            entry.isEnabled = enabled(entry.overrideKey)
            return entry
        }

        // Personal skills.
        for (name, summary) in discoverSkills(in: try router.skillsDir(profileID: profileID)) {
            entries.append(make(name, .personal, summary))
        }

        // Plugin skills (including disabled plugins, tagged so the UI can dim).
        for plugin in try plugins(profileID: profileID) {
            guard let installPath = plugin.installPath else { continue }
            let skillsDir = URL(fileURLWithPath: installPath).appendingPathComponent("skills")
            for (name, summary) in discoverSkills(in: skillsDir) {
                entries.append(make(
                    name, .plugin(pluginID: plugin.id, pluginEnabled: plugin.isEnabled), summary))
            }
        }

        // Project skills.
        if let projectPath = projectPath {
            let dir = URL(fileURLWithPath: projectPath).appendingPathComponent(".claude/skills")
            for (name, summary) in discoverSkills(in: dir) {
                entries.append(make(name, .project(path: projectPath), summary))
            }
        }
        return entries
    }

    // MARK: - Toggles

    /// Enable or disable a whole plugin via `enabledPlugins` in the account's
    /// `settings.json`. Writes an explicit boolean (keeps `false` rather than
    /// deleting the key) so the list state is unambiguous.
    public func setPlugin(id: String, enabled: Bool, profileID: String) throws {
        let url = try router.settingsJSONURL(profileID: profileID)
        try JSONFileEditor.modifyObject(at: url, createIfMissing: true, fileManager: fileManager) { obj in
            var plugins = obj["enabledPlugins"] as? [String: Any] ?? [:]
            plugins[id] = enabled
            obj["enabledPlugins"] = plugins
        }
    }

    /// Enable or disable a single skill via `skillOverrides`. Disabling writes
    /// `"off"`; enabling removes the override key so the skill returns to its
    /// default visibility (rather than pinning it to `"on"`).
    public func setSkill(_ skill: SkillEntry, enabled: Bool, profileID: String) throws {
        let url = try router.settingsJSONURL(profileID: profileID)
        let key = skill.overrideKey
        try JSONFileEditor.modifyObject(at: url, createIfMissing: true, fileManager: fileManager) { obj in
            var overrides = obj["skillOverrides"] as? [String: Any] ?? [:]
            if enabled {
                overrides.removeValue(forKey: key)
            } else {
                overrides[key] = "off"
            }
            obj["skillOverrides"] = overrides
        }
    }

    // MARK: - Delete / uninstall

    /// Permanently delete a personal skill: remove its `~/.claude/skills/<name>/`
    /// directory and drop any now-stale `skillOverrides` entry. Throws for
    /// non-personal skills (plugin/project skills aren't ours to delete).
    public func deleteSkill(_ skill: SkillEntry, profileID: String) throws {
        guard case .personal = skill.source else {
            throw SkillCatalogError.notDeletable(name: skill.name)
        }
        let dir = try router.skillsDir(profileID: profileID).appendingPathComponent(skill.name)
        if fileManager.fileExists(atPath: dir.path) {
            try fileManager.removeItem(at: dir)
        }
        let settings = try router.settingsJSONURL(profileID: profileID)
        if fileManager.fileExists(atPath: settings.path) {
            try JSONFileEditor.modifyObject(at: settings, fileManager: fileManager) { obj in
                guard var overrides = obj["skillOverrides"] as? [String: Any] else { return }
                overrides.removeValue(forKey: skill.overrideKey)
                obj["skillOverrides"] = overrides
            }
        }
    }

    /// Uninstall a plugin from an account: drop it from `enabledPlugins` and
    /// `installed_plugins.json` (so Claude stops loading it), then best-effort
    /// delete its cache directory to reclaim disk. The shared marketplace clone
    /// is never touched.
    public func uninstallPlugin(id: String, profileID: String) throws {
        // 1. enabledPlugins.
        let settings = try router.settingsJSONURL(profileID: profileID)
        if fileManager.fileExists(atPath: settings.path) {
            try JSONFileEditor.modifyObject(at: settings, fileManager: fileManager) { obj in
                guard var plugins = obj["enabledPlugins"] as? [String: Any] else { return }
                plugins.removeValue(forKey: id)
                obj["enabledPlugins"] = plugins
            }
        }
        // 2. Capture cache dirs, then remove the inventory entry.
        let inventoryURL = try router.pluginsInventoryURL(profileID: profileID)
        var cacheDirs: [URL] = []
        if fileManager.fileExists(atPath: inventoryURL.path) {
            if let records = (readDict(inventoryURL)["plugins"] as? [String: Any])?[id] as? [[String: Any]] {
                for rec in records {
                    if let dir = rebasedInstallPath(rec["installPath"] as? String, profileID: profileID) {
                        cacheDirs.append(dir)
                    }
                }
            }
            try JSONFileEditor.modifyObject(at: inventoryURL, fileManager: fileManager) { obj in
                guard var plugins = obj["plugins"] as? [String: Any] else { return }
                plugins.removeValue(forKey: id)
                obj["plugins"] = plugins
            }
        }
        // 3. Best-effort cache cleanup: remove the version dir, then prune the
        //    now-empty <name> parent. Stop there — the <marketplace> dir may
        //    hold other plugins.
        for dir in cacheDirs {
            try? fileManager.removeItem(at: dir)
            let nameDir = dir.deletingLastPathComponent()
            if let contents = try? fileManager.contentsOfDirectory(atPath: nameDir.path), contents.isEmpty {
                try? fileManager.removeItem(at: nameDir)
            }
        }
    }

    // MARK: - Helpers

    private func readDict(_ url: URL) -> [String: Any] {
        ((try? JSONFileEditor.readObject(at: url, fileManager: fileManager)) ?? nil) ?? [:]
    }

    /// Pick the install record to use: user scope preferred, then highest
    /// version whose rebased path exists on disk.
    private func bestRecord(_ records: [[String: Any]], profileID: String) -> [String: Any]? {
        let candidates = records.filter { record in
            guard let rebased = rebasedInstallPath(record["installPath"] as? String, profileID: profileID)
            else { return false }
            return fileManager.fileExists(atPath: rebased.path)
        }
        let pool = candidates.isEmpty ? records : candidates
        return pool.max { a, b in
            let va = (a["version"] as? String) ?? ""
            let vb = (b["version"] as? String) ?? ""
            return va.compare(vb, options: .numeric) == .orderedAscending
        }
    }

    /// Rewrite an `installPath` recorded under the live `~/.claude` tree onto the
    /// target profile's `config/.claude` tree.
    private func rebasedInstallPath(_ raw: String?, profileID: String) -> URL? {
        guard let raw = raw else { return nil }
        let liveDot = paths.liveClaudeDir.path
        let profileDot = paths.profileDotClaude(profileID).path
        if raw.hasPrefix(liveDot + "/") {
            return URL(fileURLWithPath: profileDot + String(raw.dropFirst(liveDot.count)))
        }
        // Already under the profile tree, or an unexpected shape: use as-is.
        return URL(fileURLWithPath: raw)
    }

    private func discoverSkillNames(in pluginCacheDir: URL) -> [String] {
        let skillsDir = pluginCacheDir.appendingPathComponent("skills")
        return discoverSkills(in: skillsDir).map(\.name)
    }

    /// Detect a plugin's non-skill components from its install dir: an MCP
    /// server (a `.mcp.json` at the root, or `mcpServers` in plugin.json),
    /// `commands/` or `agents/` dirs, and hooks (manifest `hooks` key, a
    /// `hooks/` dir, or `hooks.json`).
    private func detectComponents(
        in base: URL
    ) -> (mcp: Bool, commands: Bool, agents: Bool, hooks: Bool) {
        func hasNonEmptyDir(_ name: String) -> Bool {
            let dir = base.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue
            else { return false }
            return !((try? fileManager.contentsOfDirectory(atPath: dir.path))?.isEmpty ?? true)
        }
        func exists(_ rel: String) -> Bool {
            fileManager.fileExists(atPath: base.appendingPathComponent(rel).path)
        }
        // plugin.json lives at the root or under .claude-plugin/.
        var manifest: [String: Any] = [:]
        for rel in ["plugin.json", ".claude-plugin/plugin.json"] {
            if let m = (try? JSONFileEditor.readObject(
                at: base.appendingPathComponent(rel), fileManager: fileManager)) ?? nil {
                manifest = m
                break
            }
        }
        let mcp = exists(".mcp.json") || manifest["mcpServers"] != nil
        let hooks = manifest["hooks"] != nil || hasNonEmptyDir("hooks") || exists("hooks.json")
        return (mcp: mcp, commands: hasNonEmptyDir("commands"),
                agents: hasNonEmptyDir("agents"), hooks: hooks)
    }

    /// List skill directories under a `skills/` dir, returning (name, summary)
    /// where summary is the SKILL.md description's first line.
    private func discoverSkills(in skillsDir: URL) -> [(name: String, summary: String?)] {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: skillsDir, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var result: [(name: String, summary: String?)] = []
        for entry in entries {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue
            else { continue }
            let md = entry.appendingPathComponent("SKILL.md")
            var summary: String?
            if let contents = try? String(contentsOf: md, encoding: .utf8) {
                summary = SkillFrontmatter.parse(contents).description
            }
            result.append((name: entry.lastPathComponent, summary: summary))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
