import AppKit
import ClaudeSwitchCore

// MARK: - Supporting UI types

/// Per-tab load lifecycle. `loading` only drives a spinner when the list is
/// empty; refreshes keep the stale list visible to avoid flicker.
enum TabLoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

/// A Skills-tab group: one plugin (with a master toggle), the Personal group,
/// or a project group. Built in `loadSkillGroups`.
struct SkillGroupItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case plugin(id: String)
        case personal
        case project(path: String)
    }
    var id: String
    var title: String
    var subtitle: String?
    var kind: Kind
    /// nil for Personal/project groups (no underlying setting to flip).
    var masterEnabled: Bool?
    var skills: [SkillEntry]
    /// For plugin groups: what the plugin contributes ("9 skills · MCP server").
    /// nil for Personal/project groups.
    var caption: String? = nil

    var enabledCount: Int { skills.filter(\.isEnabled).count }
    var isPlugin: Bool { if case .plugin = kind { return true }; return false }
}

/// Hashable identity for the MCPs tab's `.task(id:)` so a load re-fires when the
/// profile, scope, or reload counter changes.
struct McpTaskKey: Hashable {
    let profileID: String?
    let scope: McpScope
    let tick: Int
}

// MARK: - Load + toggle

extension SettingsViewModel {

    var inspectedProfile: Profile? {
        guard let id = inspectedProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    func selectInspectedProfile(_ id: String) {
        guard id != inspectedProfileID else { return }
        inspectedProfileID = id
    }

    // MARK: MCPs

    /// Load the server list for the current profile + scope. Spinner shows only
    /// on a cold load (empty list); refreshes keep the existing rows.
    func loadMcpServers() async {
        guard let profileID = inspectedProfileID else {
            mcpServers = []
            mcpLoadState = .loaded
            return
        }
        if mcpServers.isEmpty { mcpLoadState = .loading }
        let scope = mcpScope
        let service = env.mcpConfig
        let key = McpTaskKey(profileID: profileID, scope: scope, tick: reloadCounter)

        let result: Result<([McpServerEntry], [ProjectRef]), Error> = await Task.detached {
            do {
                let projects = try service.knownProjects(profileID: profileID)
                let servers: [McpServerEntry]
                switch scope {
                case .user:
                    servers = try service.userServers(profileID: profileID)
                case .project(let path):
                    // Project servers (toggleable) plus the account's user
                    // servers, surfaced read-only so the project view shows
                    // everything that project actually sees.
                    let project = try service.projectServers(profileID: profileID, projectPath: path)
                    let user = try service.userServers(profileID: profileID)
                    servers = project + user
                }
                return .success((servers, projects))
            } catch {
                return .failure(error)
            }
        }.value

        // Drop stale results if the user moved on (or a newer reload fired)
        // while we were loading. Two loads for the same profile can overlap and
        // resolve out of order, so the tick is part of the identity check.
        guard key.profileID == inspectedProfileID,
              key.scope == mcpScope,
              key.tick == reloadCounter else { return }
        switch result {
        case .success(let (servers, projects)):
            mcpServers = servers
            mcpProjects = projects
            mcpLoadState = .loaded
        case .failure(let error):
            mcpLoadState = .failed(String(describing: error))
        }
    }

    /// Optimistic MCP toggle: flip the row immediately, write in the background,
    /// re-read on failure (self-healing against concurrent external edits).
    func toggleMcpServer(_ entry: McpServerEntry, on: Bool) {
        guard entry.isToggleable, let profileID = inspectedProfileID else { return }
        // Optimistic local flip.
        if let idx = mcpServers.firstIndex(where: { $0.id == entry.id }) {
            mcpServers[idx].enablement = on ? .enabled : .disabled
        }
        let service = env.mcpConfig
        let scope = entry.scope
        let name = entry.name
        Task { @MainActor in
            do {
                try await self.runMcpToggle(
                    service: service, name: name, on: on,
                    profileID: profileID, scope: scope, force: false)
            } catch McpConfigError.claudeRunning {
                if self.confirmForceWhileRunning() {
                    do {
                        try await self.runMcpToggle(
                            service: service, name: name, on: on,
                            profileID: profileID, scope: scope, force: true)
                    } catch {
                        self.presentError(error)
                        await self.revertMcp(forProfile: profileID, scope: scope)
                    }
                } else {
                    await self.revertMcp(forProfile: profileID, scope: scope)
                }
            } catch {
                self.presentError(error)
                await self.revertMcp(forProfile: profileID, scope: scope)
            }
        }
    }

    /// Re-read the server list to undo an optimistic flip — but only if the tab
    /// is still showing the account+scope we toggled. If the user has since
    /// navigated away, that list was already replaced, so a reload would just
    /// repaint the unrelated view.
    private func revertMcp(forProfile profileID: String, scope: McpScope) async {
        guard inspectedProfileID == profileID, mcpScope == scope else { return }
        await loadMcpServers()
    }

    private func runMcpToggle(
        service: McpConfigService, name: String, on: Bool,
        profileID: String, scope: McpScope, force: Bool
    ) async throws {
        try await Task.detached {
            switch scope {
            case .user:
                try service.setUserServer(name: name, enabled: on, profileID: profileID, force: force)
            case .project(let path):
                try service.setProjectServer(
                    name: name, enabled: on, profileID: profileID, projectPath: path, force: force)
            }
        }.value
    }

    /// Permanently delete a user-scope MCP server (definition + any stash),
    /// after a confirm. Optimistically drops the row; re-reads on failure.
    func deleteMcpServer(_ entry: McpServerEntry) {
        guard entry.scope == .user, let profileID = inspectedProfileID else { return }
        guard confirmDestructive(
            message: "Delete MCP server \u{201C}\(entry.name)\u{201D}?",
            informative: "Permanently removes it from \(profileLabel(profileID)). This can't be undone."
        ) else { return }
        mcpServers.removeAll { $0.id == entry.id }
        let service = env.mcpConfig
        let name = entry.name
        Task { @MainActor in
            do {
                try await self.runMcpDelete(service: service, name: name, profileID: profileID, force: false)
            } catch McpConfigError.claudeRunning {
                if self.confirmForceWhileRunning() {
                    do {
                        try await self.runMcpDelete(service: service, name: name, profileID: profileID, force: true)
                    } catch {
                        self.presentError(error)
                        await self.revertMcp(forProfile: profileID, scope: .user)
                    }
                } else {
                    await self.revertMcp(forProfile: profileID, scope: .user)
                }
            } catch {
                self.presentError(error)
                await self.revertMcp(forProfile: profileID, scope: .user)
            }
        }
    }

    private func runMcpDelete(
        service: McpConfigService, name: String, profileID: String, force: Bool
    ) async throws {
        try await Task.detached {
            try service.deleteUserServer(name: name, profileID: profileID, force: force)
        }.value
    }

    /// Open a folder picker and switch the MCP scope to it (does NOT create a
    /// repo binding — this is inspection only).
    func pickProjectScope() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Pick a project folder to inspect its .mcp.json servers."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        mcpScope = .project(path: url.path)
    }

    // MARK: Skills

    func loadSkillGroups() async {
        guard let profileID = inspectedProfileID else {
            skillGroups = []
            skillsLoadState = .loaded
            return
        }
        if skillGroups.isEmpty { skillsLoadState = .loading }
        let service = env.skillCatalog
        let tick = reloadCounter

        let result: Result<[SkillGroupItem], Error> = await Task.detached {
            do {
                let plugins = try service.plugins(profileID: profileID)
                let skills = try service.skills(profileID: profileID)
                return .success(Self.groupSkills(plugins: plugins, skills: skills))
            } catch {
                return .failure(error)
            }
        }.value

        // Drop stale results: a newer reload (tick bump) or a profile switch
        // supersedes an in-flight load that resolves late.
        guard profileID == inspectedProfileID, tick == reloadCounter else { return }
        switch result {
        case .success(let groups):
            skillGroups = groups
            skillsLoadState = .loaded
        case .failure(let error):
            skillsLoadState = .failed(String(describing: error))
        }
    }

    /// Assemble plugin / personal / project groups from a flat skill list.
    nonisolated static func groupSkills(
        plugins: [PluginEntry], skills: [SkillEntry]
    ) -> [SkillGroupItem] {
        var groups: [SkillGroupItem] = []

        // Plugin groups, in plugin order; include plugins with zero skills so
        // their master toggle is still reachable.
        for plugin in plugins {
            let pluginSkills = skills.filter {
                if case .plugin(let id, _) = $0.source { return id == plugin.id }
                return false
            }
            groups.append(SkillGroupItem(
                id: "plugin:\(plugin.id)",
                title: plugin.name,
                subtitle: plugin.marketplace.isEmpty ? nil : plugin.marketplace,
                kind: .plugin(id: plugin.id),
                masterEnabled: plugin.isEnabled,
                skills: pluginSkills,
                caption: plugin.contributionSummary))
        }

        // Personal group.
        let personal = skills.filter { if case .personal = $0.source { return true }; return false }
        if !personal.isEmpty {
            groups.append(SkillGroupItem(
                id: "personal", title: "Personal", subtitle: "~/.claude/skills",
                kind: .personal, masterEnabled: nil, skills: personal))
        }

        // Project groups, one per distinct project path.
        var seenProjects: [String] = []
        for skill in skills {
            if case .project(let path) = skill.source, !seenProjects.contains(path) {
                seenProjects.append(path)
            }
        }
        for path in seenProjects {
            let projectSkills = skills.filter {
                if case .project(let p) = $0.source { return p == path }
                return false
            }
            groups.append(SkillGroupItem(
                id: "project:\(path)",
                title: URL(fileURLWithPath: path).lastPathComponent,
                subtitle: homeShortenedPath(path),
                kind: .project(path: path),
                masterEnabled: nil,
                skills: projectSkills))
        }
        return groups
    }

    /// Optimistic plugin master toggle.
    func togglePlugin(_ group: SkillGroupItem, on: Bool) {
        guard case .plugin(let pluginID) = group.kind, let profileID = inspectedProfileID else { return }
        if let idx = skillGroups.firstIndex(where: { $0.id == group.id }) {
            skillGroups[idx].masterEnabled = on
        }
        let service = env.skillCatalog
        Task { @MainActor in
            do {
                try await Task.detached {
                    try service.setPlugin(id: pluginID, enabled: on, profileID: profileID)
                }.value
            } catch {
                self.presentError(error)
                await self.revertSkills(forProfile: profileID)
            }
        }
    }

    /// Optimistic individual skill toggle.
    func toggleSkill(_ skill: SkillEntry, in group: SkillGroupItem, on: Bool) {
        guard let profileID = inspectedProfileID else { return }
        if let gIdx = skillGroups.firstIndex(where: { $0.id == group.id }),
           let sIdx = skillGroups[gIdx].skills.firstIndex(where: { $0.id == skill.id }) {
            skillGroups[gIdx].skills[sIdx].isEnabled = on
        }
        let service = env.skillCatalog
        Task { @MainActor in
            do {
                try await Task.detached {
                    try service.setSkill(skill, enabled: on, profileID: profileID)
                }.value
            } catch {
                self.presentError(error)
                await self.revertSkills(forProfile: profileID)
            }
        }
    }

    /// Re-read skills to undo an optimistic flip, only if still showing that
    /// account (see `revertMcp`).
    private func revertSkills(forProfile profileID: String) async {
        guard inspectedProfileID == profileID else { return }
        await loadSkillGroups()
    }

    /// Permanently delete a personal skill (folder + any override), after a
    /// confirm. Optimistically removes the row; re-reads on failure.
    func deleteSkill(_ skill: SkillEntry, in group: SkillGroupItem) {
        guard case .personal = skill.source, let profileID = inspectedProfileID else { return }
        guard confirmDestructive(
            message: "Delete skill \u{201C}\(skill.name)\u{201D}?",
            informative: "Permanently removes this skill from \(profileLabel(profileID)). This can't be undone."
                + runningSessionNote(profileID)
        ) else { return }
        if let gIdx = skillGroups.firstIndex(where: { $0.id == group.id }) {
            skillGroups[gIdx].skills.removeAll { $0.id == skill.id }
        }
        let service = env.skillCatalog
        Task { @MainActor in
            do {
                try await Task.detached { try service.deleteSkill(skill, profileID: profileID) }.value
            } catch {
                self.presentError(error)
                await self.revertSkills(forProfile: profileID)
            }
        }
    }

    /// Uninstall a plugin from the inspected account, after a confirm.
    /// Optimistically removes the group; re-reads on failure.
    func uninstallPlugin(_ group: SkillGroupItem) {
        guard case .plugin(let pluginID) = group.kind, let profileID = inspectedProfileID else { return }
        guard confirmDestructive(
            message: "Uninstall \u{201C}\(group.title)\u{201D}?",
            informative: "Removes this plugin and its skills from \(profileLabel(profileID)) and deletes its cached files. Re-add it later from the plugin marketplace. This can't be undone."
                + runningSessionNote(profileID)
        ) else { return }
        skillGroups.removeAll { $0.id == group.id }
        let service = env.skillCatalog
        Task { @MainActor in
            do {
                try await Task.detached { try service.uninstallPlugin(id: pluginID, profileID: profileID) }.value
            } catch {
                self.presentError(error)
                await self.revertSkills(forProfile: profileID)
            }
        }
    }

    // MARK: Shared

    /// Display label for the account a destructive action targets.
    private func profileLabel(_ profileID: String) -> String {
        profiles.first { $0.id == profileID }.map { "\u{201C}\($0.shownName)\u{201D}" } ?? "this account"
    }

    /// Heads-up appended to a destructive confirm when it targets the active
    /// account and a session is open (the files back a running session).
    private func runningSessionNote(_ profileID: String) -> String {
        guard profileID == activeProfileID, env.claude.isClaudeRunning() else { return "" }
        return "\n\nA Claude Code session is running on this account. Close it for a clean removal."
    }

    /// A warning-styled confirm dialog for permanent deletions.
    private func confirmDestructive(message: String, informative: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = informative
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Modal confirm mirroring the switch flow's "session running" prompt.
    private func confirmForceWhileRunning() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "A Claude Code session is running."
        alert.informativeText =
            "This edits the active account's live config. A running session may " +
            "overwrite the change when it next saves. Apply anyway?"
        alert.addButton(withTitle: "Apply Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
