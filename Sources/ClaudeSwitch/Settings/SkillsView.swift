import SwiftUI
import ClaudeSwitchCore

/// Skills tab: per-account on/off for plugins (master toggle) and individual
/// skills, grouped and searchable. Project skills appear as their own inline
/// groups; there is no scope switcher (skills are overwhelmingly user-level).
struct SkillsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var query: String = ""
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .settingsTabBackground()
        .task(id: SkillTaskKey(
            profileID: viewModel.inspectedProfileID,
            tick: viewModel.reloadCounter)
        ) {
            await viewModel.loadSkillGroups()
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Skills")
                    .font(.title2.weight(.semibold))
                Text("Enable plugins and individual skills per account.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !viewModel.profiles.isEmpty {
                HStack(spacing: 8) {
                    ProfilePickerMenu(
                        profiles: viewModel.profiles,
                        selectedID: viewModel.inspectedProfileID,
                        onSelect: { viewModel.selectInspectedProfile($0) })
                    searchField
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("Search skills", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: 220)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(Color.secondary.opacity(0.10)))
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if viewModel.profiles.isEmpty {
            InspectorStateView(kind: .empty(
                icon: "sparkles",
                title: "No accounts yet",
                message: "Add an account first from the menu bar, then manage its skills here."))
        } else {
            switch viewModel.skillsLoadState {
            case .loading where viewModel.skillGroups.isEmpty:
                InspectorStateView(kind: .loading("Reading skills…"))
            case .failed(let message) where viewModel.skillGroups.isEmpty:
                InspectorStateView(kind: .error(message: message) {
                    Task { await viewModel.loadSkillGroups() }
                })
            default:
                groupedContent
            }
        }
    }

    @ViewBuilder
    private var groupedContent: some View {
        let groups = filteredGroups
        if viewModel.skillGroups.isEmpty {
            InspectorStateView(kind: .empty(
                icon: "sparkles",
                title: "No skills found",
                message: "This account has no plugins or skills installed."))
        } else if groups.isEmpty {
            InspectorStateView(kind: .empty(
                icon: "magnifyingglass",
                title: "No matches",
                message: "No skills match \u{201C}\(query)\u{201D}."))
        } else {
            let plugins = groups.filter { $0.isPlugin }
            let personal = groups.first { if case .personal = $0.kind { return true }; return false }
            let projects = groups.filter { if case .project = $0.kind { return true }; return false }
            ScrollView {
                VStack(spacing: 4) {
                    if !plugins.isEmpty {
                        SectionLabel(text: "Plugins")
                        ForEach(plugins) { group in
                            SkillGroupView(
                                viewModel: viewModel,
                                group: group,
                                isExpanded: isExpanded(group),
                                onToggleExpand: { toggleExpand(group) })
                        }
                    }
                    if let personal, !personal.skills.isEmpty {
                        SectionLabel(text: "Personal")
                        ForEach(personal.skills) { skill in
                            SwitchRow(
                                title: skill.name,
                                subtitle: skill.summary,
                                onDelete: { viewModel.deleteSkill(skill, in: personal) },
                                isOn: skill.isEnabled,
                                onToggle: { viewModel.toggleSkill(skill, in: personal, on: $0) })
                        }
                    }
                    ForEach(projects) { project in
                        SectionLabel(text: "Project \u{00B7} \(project.title)")
                        ForEach(project.skills) { skill in
                            SwitchRow(
                                title: skill.name,
                                subtitle: skill.summary,
                                isOn: skill.isEnabled,
                                onToggle: { viewModel.toggleSkill(skill, in: project, on: $0) })
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Search + expansion

    /// Groups filtered by the query: a group survives if its title matches
    /// (keeping all its skills) or any of its skills match (keeping the matches).
    private var filteredGroups: [SkillGroupItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return viewModel.skillGroups }
        var result: [SkillGroupItem] = []
        for group in viewModel.skillGroups {
            if group.title.localizedCaseInsensitiveContains(q) {
                result.append(group)
                continue
            }
            let matches = group.skills.filter {
                $0.name.localizedCaseInsensitiveContains(q)
                    || ($0.summary?.localizedCaseInsensitiveContains(q) ?? false)
            }
            if !matches.isEmpty {
                var copy = group
                copy.skills = matches
                result.append(copy)
            }
        }
        return result
    }

    /// While searching, every surviving group is expanded; otherwise honor the
    /// user's stored expansion.
    private func isExpanded(_ group: SkillGroupItem) -> Bool {
        query.trimmingCharacters(in: .whitespaces).isEmpty
            ? expanded.contains(group.id)
            : true
    }

    private func toggleExpand(_ group: SkillGroupItem) {
        if expanded.contains(group.id) {
            expanded.remove(group.id)
        } else {
            expanded.insert(group.id)
        }
    }
}

// MARK: - Group view

private struct SkillGroupView: View {
    @ObservedObject var viewModel: SettingsViewModel
    let group: SkillGroupItem
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    @State private var isHovering = false

    /// Only plugins that ship skills are expandable; a no-skill plugin
    /// (MCP-only, etc.) is just a row.
    private var hasSkills: Bool { !group.skills.isEmpty }

    var body: some View {
        VStack(spacing: 4) {
            headerRow
            if isExpanded && hasSkills {
                ForEach(group.skills) { skill in
                    skillRow(skill)
                }
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 12)
                .opacity(hasSkills ? 1 : 0)
            Image(systemName: groupIcon)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(groupCaption)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if group.isPlugin {
                Button(role: .destructive) { viewModel.uninstallPlugin(group) } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                }
                    .buttonStyle(.borderless)
                    .opacity(isHovering ? 1 : 0)
                    // Don't let the invisible button swallow the row's
                    // tap-to-expand when the user isn't hovering.
                    .allowsHitTesting(isHovering)
                    .help("Uninstall this plugin from the account")
                if let on = group.masterEnabled {
                    Toggle("", isOn: Binding(
                        get: { on },
                        set: { viewModel.togglePlugin(group, on: $0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.secondary.opacity(0.08) : Color.clear))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture { if hasSkills { onToggleExpand() } }
        .animation(.easeInOut(duration: 0.12), value: isHovering)
        .animation(.easeInOut(duration: 0.12), value: isExpanded)
        .padding(.horizontal, 12)
    }

    private func skillRow(_ skill: SkillEntry) -> some View {
        // Dim + disable a skill whose parent plugin is off; its own state is
        // remembered, just not reachable until the plugin is back on.
        let pluginOff = group.isPlugin && (group.masterEnabled == false)
        // Only personal skills are deletable; plugin skills are plugin-managed
        // and project skills live in the repo.
        let onDelete: (() -> Void)? = {
            if case .personal = group.kind { return { viewModel.deleteSkill(skill, in: group) } }
            return nil
        }()
        return SwitchRow(
            title: skill.name,
            subtitle: skill.summary,
            isDimmed: pluginOff,
            isDisabled: pluginOff,
            indent: 30,
            onDelete: onDelete,
            isOn: skill.isEnabled,
            onToggle: { viewModel.toggleSkill(skill, in: group, on: $0) })
    }

    private var groupIcon: String {
        switch group.kind {
        case .plugin:   return "puzzlepiece.extension"
        case .personal: return "person"
        case .project:  return "folder"
        }
    }

    private var groupCaption: String {
        // For plugins: the honest contribution ("9 skills · MCP server"), with
        // the enabled-count appended only when some skills are off, so a fully
        // on plugin stays clean.
        if group.isPlugin {
            let base = group.caption ?? "Plugin"
            if group.skills.count > group.enabledCount {
                return "\(base) \u{00B7} \(group.enabledCount)/\(group.skills.count) on"
            }
            return base
        }
        if let subtitle = group.subtitle { return subtitle }
        return "\(group.skills.count) skills"
    }
}

// MARK: - Task key

/// Hashable identity for the Skills tab's `.task(id:)`.
struct SkillTaskKey: Hashable {
    let profileID: String?
    let tick: Int
}
