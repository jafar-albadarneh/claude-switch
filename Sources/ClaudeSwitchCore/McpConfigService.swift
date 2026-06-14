import Foundation

public enum McpConfigError: Error, Equatable {
    /// The profile has no `.claude.json` snapshot, so an enable can't be
    /// written. (Discovery still works — a never-launched profile just has no
    /// servers.)
    case profileConfigMissing(profileID: String)
    /// Asked to enable/disable a server that exists in neither the live config
    /// nor the stash.
    case serverNotFound(name: String)
    /// A Claude Code session is running and we'd be editing the live
    /// `.claude.json` of the active profile. Mirror of `SwitchError.claudeRunning`;
    /// callers retry with `force: true` after confirming.
    case claudeRunning
}

extension McpConfigError: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .profileConfigMissing(id):
            return "This account has no .claude.json yet (id \(id)). Launch Claude Code once with it active, then try again."
        case let .serverNotFound(name):
            return "MCP server \"\(name)\" was not found."
        case .claudeRunning:
            return "A Claude Code session is running."
        }
    }
}

/// A project folder the MCPs-tab scope picker can offer.
public struct ProjectRef: Equatable, Identifiable {
    public var path: String
    public var hasMcpJson: Bool
    public var fromBinding: Bool
    /// Folder modification time (`ls -lt` semantics), for recency sorting.
    public var lastModified: Date?
    public var id: String { path }

    public init(path: String, hasMcpJson: Bool, fromBinding: Bool, lastModified: Date? = nil) {
        self.path = path
        self.hasMcpJson = hasMcpJson
        self.fromBinding = fromBinding
        self.lastModified = lastModified
    }
}

/// Discovers and toggles MCP servers for a profile, at user scope (the
/// account's `.claude.json` `mcpServers`, with a sidecar stash for disabled
/// ones) and project scope (a repo's `.mcp.json`, toggled per-account via the
/// `enabledMcpjsonServers` / `disabledMcpjsonServers` arrays).
///
/// `Sendable`: all stored state is immutable (`let`) and every operation is a
/// pure read-modify-write against disk with no in-memory shared mutable state,
/// so instances cross the GUI's `Task.detached` boundary safely.
public final class McpConfigService: @unchecked Sendable {
    private let paths: Paths
    private let store: ProfileStore
    private let bindingsStore: BindingsStore
    private let disabledStore: DisabledMcpStore
    private let router: ClaudeConfigRouter
    private let fileManager: FileManager
    private let isClaudeRunning: () -> Bool
    private let logger: ((String) -> Void)?

    public init(
        paths: Paths,
        store: ProfileStore,
        bindingsStore: BindingsStore,
        fileManager: FileManager = .default,
        isClaudeRunning: @escaping () -> Bool,
        logger: ((String) -> Void)? = nil
    ) {
        self.paths = paths
        self.store = store
        self.bindingsStore = bindingsStore
        self.disabledStore = DisabledMcpStore(paths: paths, fileManager: fileManager)
        self.router = ClaudeConfigRouter(paths: paths, store: store, fileManager: fileManager)
        self.fileManager = fileManager
        self.isClaudeRunning = isClaudeRunning
        self.logger = logger
    }

    // MARK: - User scope

    /// User-scope servers for a profile: the live `mcpServers` (enabled) plus
    /// stashed ones (disabled). Reconciles a name present in both — live wins,
    /// and the redundant stash entry is dropped — which self-heals the case
    /// where the user re-added a server by hand while it was stashed.
    public func userServers(profileID: String) throws -> [McpServerEntry] {
        let claudeURL = try router.claudeJSONURL(profileID: profileID)
        let root = readDict(claudeURL)
        let live = (root["mcpServers"] as? [String: Any]) ?? [:]

        var stash = disabledStore.load(profileID: profileID)
        for name in stash.keys where live[name] != nil {
            // Live definition wins; drop the now-redundant stash entry.
            _ = try? disabledStore.removeStash(name: name, profileID: profileID)
            stash.removeValue(forKey: name)
            logger?("McpConfig: reconciled \"\(name)\" — live def wins over stash.")
        }

        var entries: [McpServerEntry] = []
        for (name, value) in live {
            let def = value as? [String: Any] ?? [:]
            entries.append(McpServerEntry(
                name: name, scope: .user, origin: .userConfig, enablement: .enabled,
                transport: transport(of: def), detail: detail(of: def)))
        }
        for (name, def) in stash {
            entries.append(McpServerEntry(
                name: name, scope: .user, origin: .stashed, enablement: .disabled,
                transport: transport(of: def), detail: detail(of: def)))
        }
        return entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Enable or disable a user-scope server without losing its definition.
    ///
    /// Disable: stash the definition first, then remove it from `mcpServers`.
    /// Enable: insert into `mcpServers` first, then drop the stash entry.
    /// Either ordering leaves the def recoverable if we crash mid-toggle — the
    /// next `userServers` reconciliation resolves the duplicate in favor of live.
    public func setUserServer(
        name: String, enabled: Bool, profileID: String, force: Bool = false
    ) throws {
        let claudeURL = try router.claudeJSONURL(profileID: profileID)
        let active = try router.isActive(profileID: profileID)
        if active && !force && isClaudeRunning() {
            throw McpConfigError.claudeRunning
        }

        if enabled {
            let stashed = disabledStore.load(profileID: profileID)[name]
            let root = readDict(claudeURL)
            let liveHas = ((root["mcpServers"] as? [String: Any])?[name]) != nil
            if stashed == nil {
                if liveHas { return }  // already enabled, nothing to do
                throw McpConfigError.serverNotFound(name: name)
            }
            // Insert into live first (so a crash leaves it recoverable), then
            // clear the stash. If live already had it (manual re-add), keep live.
            if !liveHas, let def = stashed {
                guard fileManager.fileExists(atPath: claudeURL.path) else {
                    throw McpConfigError.profileConfigMissing(profileID: profileID)
                }
                try JSONFileEditor.modifyObject(at: claudeURL, fileManager: fileManager) { obj in
                    var servers = obj["mcpServers"] as? [String: Any] ?? [:]
                    servers[name] = def
                    obj["mcpServers"] = servers
                }
            }
            try disabledStore.removeStash(name: name, profileID: profileID)
        } else {
            let root = readDict(claudeURL)
            let def = (root["mcpServers"] as? [String: Any])?[name] as? [String: Any]
            guard let def = def else {
                // Already not live — if it's stashed we're already disabled.
                if disabledStore.load(profileID: profileID)[name] != nil { return }
                throw McpConfigError.serverNotFound(name: name)
            }
            // Stash first (recoverable), then delete from live.
            try disabledStore.stash(name: name, definition: def, profileID: profileID)
            try JSONFileEditor.modifyObject(at: claudeURL, fileManager: fileManager) { obj in
                var servers = obj["mcpServers"] as? [String: Any] ?? [:]
                servers.removeValue(forKey: name)
                obj["mcpServers"] = servers
            }
        }
    }

    /// Permanently remove a user-scope server: drop it from `mcpServers` and
    /// clear any stash entry. Idempotent (deleting an absent server is a no-op).
    /// Unlike `setUserServer(enabled: false)`, nothing is kept for restore.
    public func deleteUserServer(name: String, profileID: String, force: Bool = false) throws {
        let claudeURL = try router.claudeJSONURL(profileID: profileID)
        let active = try router.isActive(profileID: profileID)
        if active && !force && isClaudeRunning() {
            throw McpConfigError.claudeRunning
        }
        if fileManager.fileExists(atPath: claudeURL.path) {
            try JSONFileEditor.modifyObject(at: claudeURL, fileManager: fileManager) { obj in
                guard var servers = obj["mcpServers"] as? [String: Any] else { return }
                servers.removeValue(forKey: name)
                obj["mcpServers"] = servers
            }
        }
        _ = try? disabledStore.removeStash(name: name, profileID: profileID)
    }

    // MARK: - Project scope

    /// Servers visible to a profile inside a project: the repo's `.mcp.json`
    /// servers (with per-account enablement) plus any local-scope servers in
    /// `projects[path].mcpServers` (read-only in v1).
    public func projectServers(profileID: String, projectPath: String) throws -> [McpServerEntry] {
        let mcpJsonURL = URL(fileURLWithPath: projectPath).appendingPathComponent(".mcp.json")
        let declared = (readDict(mcpJsonURL)["mcpServers"] as? [String: Any]) ?? [:]

        let claudeURL = try router.claudeJSONURL(profileID: profileID)
        let root = readDict(claudeURL)
        let projectEntry = projectEntry(in: root, path: projectPath)
        let enabledList = (projectEntry?["enabledMcpjsonServers"] as? [String]) ?? []
        let disabledList = (projectEntry?["disabledMcpjsonServers"] as? [String]) ?? []
        let enableAll = (projectEntry?["enableAllProjectMcpServers"] as? Bool) ?? false

        var entries: [McpServerEntry] = []
        for (name, value) in declared {
            let def = value as? [String: Any] ?? [:]
            // Precedence matches Claude Code: an explicit entry in
            // `disabledMcpjsonServers` wins over `enableAllProjectMcpServers`,
            // so toggling an enable-all server off (which appends to the
            // disabled array) takes effect without clearing the global flag.
            let enablement: McpEnablement
            if disabledList.contains(name) {
                enablement = .disabled
            } else if enabledList.contains(name) || enableAll {
                enablement = .enabled
            } else {
                enablement = .undecided
            }
            entries.append(McpServerEntry(
                name: name, scope: .project(path: projectPath), origin: .projectMcpJson,
                enablement: enablement, transport: transport(of: def), detail: detail(of: def)))
        }
        // Local-scope servers: read-only listing in v1.
        if let local = projectEntry?["mcpServers"] as? [String: Any] {
            for (name, value) in local {
                let def = value as? [String: Any] ?? [:]
                entries.append(McpServerEntry(
                    name: name, scope: .project(path: projectPath), origin: .projectLocal,
                    enablement: .enabled, transport: transport(of: def), detail: detail(of: def),
                    isToggleable: false))
            }
        }
        return entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Toggle a project `.mcp.json` server for this account by writing the
    /// `enabledMcpjsonServers` / `disabledMcpjsonServers` arrays under
    /// `projects[path]` in the account's `.claude.json`. Creates the project
    /// entry if the account never opened the project. Repo files are never
    /// written.
    public func setProjectServer(
        name: String, enabled: Bool, profileID: String, projectPath: String, force: Bool = false
    ) throws {
        let claudeURL = try router.claudeJSONURL(profileID: profileID)
        let active = try router.isActive(profileID: profileID)
        if active && !force && isClaudeRunning() {
            throw McpConfigError.claudeRunning
        }
        guard fileManager.fileExists(atPath: claudeURL.path) else {
            throw McpConfigError.profileConfigMissing(profileID: profileID)
        }
        // Match an existing project key (raw path, else normalized); create
        // under the normalized form when none exists.
        let root = readDict(claudeURL)
        let key = projectKey(in: root, path: projectPath) ?? Binding.normalize(projectPath)

        try JSONFileEditor.modifyObject(at: claudeURL, fileManager: fileManager) { obj in
            var projects = obj["projects"] as? [String: Any] ?? [:]
            var entry = projects[key] as? [String: Any] ?? [:]
            var enabledList = entry["enabledMcpjsonServers"] as? [String] ?? []
            var disabledList = entry["disabledMcpjsonServers"] as? [String] ?? []
            enabledList.removeAll { $0 == name }
            disabledList.removeAll { $0 == name }
            if enabled {
                enabledList.append(name)
            } else {
                disabledList.append(name)
            }
            entry["enabledMcpjsonServers"] = enabledList
            entry["disabledMcpjsonServers"] = disabledList
            projects[key] = entry
            obj["projects"] = projects
        }
    }

    // MARK: - Project discovery

    /// Folders the scope picker can offer: the union of binding prefixes and the
    /// profile's seen `.claude.json` project keys, filtered to directories that
    /// still exist. Sorted, deduped.
    public func knownProjects(profileID: String) throws -> [ProjectRef] {
        let bindingPrefixes = ((try? bindingsStore.load()) ?? []).map { $0.prefix }
        let claudeURL = try router.claudeJSONURL(profileID: profileID)
        let root = readDict(claudeURL)
        let projectKeys = ((root["projects"] as? [String: Any])?.keys).map(Array.init) ?? []

        let bindingSet = Set(bindingPrefixes.map(Binding.normalize))
        var seen = Set<String>()
        var refs: [ProjectRef] = []
        for path in (bindingPrefixes + projectKeys) {
            let normalized = Binding.normalize(path)
            guard !seen.contains(normalized) else { continue }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: normalized, isDirectory: &isDir), isDir.boolValue
            else { continue }
            seen.insert(normalized)
            let mcpJson = URL(fileURLWithPath: normalized).appendingPathComponent(".mcp.json")
            let mtime = (try? fileManager.attributesOfItem(atPath: normalized)[.modificationDate]) as? Date
            refs.append(ProjectRef(
                path: normalized,
                hasMcpJson: fileManager.fileExists(atPath: mcpJson.path),
                fromBinding: bindingSet.contains(normalized),
                lastModified: mtime))
        }
        // Most recently touched first (ls -lt); undated folders sort last,
        // alphabetical as a stable tiebreak.
        return refs.sorted { a, b in
            switch (a.lastModified, b.lastModified) {
            case let (x?, y?):
                if x != y { return x > y }
                return a.path.localizedCaseInsensitiveCompare(b.path) == .orderedAscending
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                return a.path.localizedCaseInsensitiveCompare(b.path) == .orderedAscending
            }
        }
    }

    // MARK: - Helpers

    /// Read a JSON object as a non-optional dict (missing/unreadable → empty).
    private func readDict(_ url: URL) -> [String: Any] {
        ((try? JSONFileEditor.readObject(at: url, fileManager: fileManager)) ?? nil) ?? [:]
    }

    /// Find a project entry by raw path, falling back to the normalized path
    /// (Claude stores the cwd it saw, which may differ from the symlink-resolved
    /// form).
    private func projectEntry(in root: [String: Any], path: String) -> [String: Any]? {
        guard let key = projectKey(in: root, path: path),
              let projects = root["projects"] as? [String: Any] else { return nil }
        return projects[key] as? [String: Any]
    }

    private func projectKey(in root: [String: Any], path: String) -> String? {
        guard let projects = root["projects"] as? [String: Any] else { return nil }
        if projects[path] != nil { return path }
        let normalized = Binding.normalize(path)
        if projects[normalized] != nil { return normalized }
        return nil
    }

    private func transport(of def: [String: Any]) -> String? {
        if let type = def["type"] as? String { return type }
        if def["url"] != nil { return "http" }
        if def["command"] != nil { return "stdio" }
        return nil
    }

    private func detail(of def: [String: Any]) -> String? {
        if let url = def["url"] as? String { return url }
        if let command = def["command"] as? String {
            let args = (def["args"] as? [String]) ?? []
            return ([command] + args).joined(separator: " ")
        }
        return nil
    }
}
