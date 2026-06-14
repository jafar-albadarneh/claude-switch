import SwiftUI
import ClaudeSwitchCore

/// MCPs tab: per-account on/off toggles for MCP servers, at user scope or a
/// specific project's `.mcp.json`. Servers visible from user scope while a
/// project is selected are shown read-only with a jump back to user scope.
struct McpsView: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .settingsTabBackground()
        .task(id: McpTaskKey(
            profileID: viewModel.inspectedProfileID,
            scope: viewModel.mcpScope,
            tick: viewModel.reloadCounter)
        ) {
            await viewModel.loadMcpServers()
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("MCP Servers")
                    .font(.title2.weight(.semibold))
                Text("Turn servers on or off per account. Changes apply the next time that account starts a session.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !viewModel.profiles.isEmpty {
                HStack(spacing: 8) {
                    ProfilePickerMenu(
                        profiles: viewModel.profiles,
                        selectedID: viewModel.inspectedProfileID,
                        onSelect: { viewModel.selectInspectedProfile($0) })
                    ScopePickerMenu(viewModel: viewModel)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if viewModel.profiles.isEmpty {
            InspectorStateView(kind: .empty(
                icon: "server.rack",
                title: "No accounts yet",
                message: "Add an account first from the menu bar, then manage its MCP servers here."))
        } else {
            switch viewModel.mcpLoadState {
            case .loading where viewModel.mcpServers.isEmpty:
                InspectorStateView(kind: .loading("Reading MCP config…"))
            case .failed(let message) where viewModel.mcpServers.isEmpty:
                InspectorStateView(kind: .error(message: message) {
                    Task { await viewModel.loadMcpServers() }
                })
            default:
                if viewModel.mcpServers.isEmpty {
                    emptyState
                } else {
                    serverList
                }
            }
        }
    }

    private var emptyState: some View {
        let isProject: Bool = { if case .project = viewModel.mcpScope { return true }; return false }()
        return InspectorStateView(kind: .empty(
            icon: "server.rack",
            title: isProject ? "No project servers" : "No user-level MCP servers",
            message: isProject
                ? "This project has no .mcp.json servers. User-scope servers appear under the User scope."
                : "This account has no MCP servers configured at user scope."))
    }

    private var serverList: some View {
        ScrollView {
            VStack(spacing: 4) {
                if case .project = viewModel.mcpScope {
                    projectScopeSections
                } else {
                    ForEach(viewModel.mcpServers) { server in
                        toggleRow(server)
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: - Project scope sections

    @ViewBuilder
    private var projectScopeSections: some View {
        let projectServers = viewModel.mcpServers.filter {
            $0.origin == .projectMcpJson || $0.origin == .projectLocal
        }
        // User-scope servers, surfaced read-only inside a project view.
        let userServers = viewModel.mcpServers.filter {
            $0.origin == .userConfig || $0.origin == .stashed
        }
        if !projectServers.isEmpty {
            SectionLabel(text: "Project — .mcp.json")
            ForEach(projectServers) { server in
                if server.isToggleable {
                    toggleRow(server)
                } else {
                    localServerRow(server)
                }
            }
        }
        if !userServers.isEmpty {
            SectionLabel(text: "From User Scope")
            ForEach(userServers) { server in
                userServerRow(server)
            }
        }
    }

    // MARK: - Rows

    /// A live toggle row (user scope, or a project `.mcp.json` server). Only
    /// user-scope servers (which claude-switch owns) get a delete affordance;
    /// `.mcp.json` servers live in the repo.
    private func toggleRow(_ server: McpServerEntry) -> some View {
        let onDelete: (() -> Void)? = server.scope == .user
            ? { viewModel.deleteMcpServer(server) } : nil
        return SwitchRow(
            title: server.name,
            subtitle: subtitle(for: server),
            onDelete: onDelete,
            isOn: server.isOn,
            onToggle: { viewModel.toggleMcpServer(server, on: $0) })
    }

    /// A read-only local-scope server (`projects[path].mcpServers`).
    private func localServerRow(_ server: McpServerEntry) -> some View {
        ToggleSettingRow(
            title: server.name,
            subtitle: subtitle(for: server),
            badge: "local"
        ) {
            Text(server.isOn ? "On" : "Off")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    /// A user-scope server shown inside a project view: read-only, with a hover
    /// jump back to User scope where it can be toggled. (A toggle here would
    /// silently affect every project, which Claude Code can't express.)
    private func userServerRow(_ server: McpServerEntry) -> some View {
        UserScopeMcpRow(
            server: server,
            subtitle: subtitle(for: server),
            onJumpToUserScope: { viewModel.mcpScope = .user })
    }

    private func subtitle(for server: McpServerEntry) -> String? {
        switch (server.transport, server.detail) {
        case let (transport?, detail?): return "\(transport) · \(detail)"
        case let (transport?, nil):     return transport
        case let (nil, detail?):        return detail
        default:                        return nil
        }
    }
}

// MARK: - User-scope server row (read-only inside a project)

private struct UserScopeMcpRow: View {
    let server: McpServerEntry
    let subtitle: String?
    let onJumpToUserScope: () -> Void
    @State private var isHovering = false

    var body: some View {
        ToggleSettingRow(
            title: server.name,
            subtitle: subtitle,
            badge: "user"
        ) {
            HStack(spacing: 8) {
                Button("Edit in User scope", action: onJumpToUserScope)
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    .opacity(isHovering ? 1 : 0)
                Text(server.isOn ? "On" : "Off")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .onHover { isHovering = $0 }
    }
}

// MARK: - Scope picker

/// Capsule button that opens a searchable popover to pick "User" or a project
/// folder. Folders come from the profile's known projects (bindings + seen
/// projects, most-recently-touched first), filtered by the search box, plus an
/// Add Folder… escape hatch. A plain `Menu` can't search and gets unusable when
/// the list is long, hence the popover.
private struct ScopePickerMenu: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var showPopover = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var label: String {
        switch viewModel.mcpScope {
        case .user: return "User"
        case .project(let path): return URL(fileURLWithPath: path).lastPathComponent
        }
    }

    private var filteredProjects: [ProjectRef] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return viewModel.mcpProjects }
        return viewModel.mcpProjects.filter {
            homeShortenedPath($0.path).localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        Button { showPopover = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(label)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 220)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.secondary.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            popoverBody
        }
    }

    private var popoverBody: some View {
        VStack(spacing: 0) {
            // Search field.
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Search folders", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($searchFocused)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            Divider()

            ScrollView {
                VStack(spacing: 1) {
                    // "User" — pinned, shown unless filtered out by the query.
                    if query.isEmpty || "user".localizedCaseInsensitiveContains(query) {
                        ScopeRow(
                            title: "User", systemImage: "person",
                            isSelected: viewModel.mcpScope == .user
                        ) { select(.user) }
                    }
                    ForEach(filteredProjects) { project in
                        ScopeRow(
                            title: homeShortenedPath(project.path),
                            systemImage: project.hasMcpJson ? "folder.fill" : "folder",
                            isSelected: viewModel.mcpScope == .project(path: project.path)
                        ) { select(.project(path: project.path)) }
                    }
                    if !query.isEmpty && filteredProjects.isEmpty {
                        Text("No folders match \u{201C}\(query)\u{201D}")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 320)

            Divider()
            ScopeRow(title: "Add Folder…", systemImage: "plus", isSelected: false) {
                showPopover = false
                viewModel.pickProjectScope()
            }
            .padding(.vertical, 2)
        }
        .frame(width: 340)
        .onAppear { searchFocused = true }
        .onDisappear { query = "" }
    }

    private func select(_ scope: McpScope) {
        viewModel.mcpScope = scope
        showPopover = false
    }
}

/// One selectable row inside the scope popover: icon + title, a checkmark when
/// selected, hover highlight.
private struct ScopeRow: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let onTap: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovering ? Color.secondary.opacity(0.12) : Color.clear))
            .padding(.horizontal, 6)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
