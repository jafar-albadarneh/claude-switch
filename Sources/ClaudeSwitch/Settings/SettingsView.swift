import SwiftUI
import ClaudeSwitchCore

/// Root of the Settings window. Sidebar + content using NavigationSplitView,
/// styled in the same vein as macOS System Settings.
///
/// We hand-roll the sidebar as a VStack of Buttons rather than using
/// `List(selection:)`. Two earlier attempts with List failed: with the
/// Identifiable-data overload the auto-tag (`String`) didn't match a
/// `Section?` selection so clicks were swallowed, and even after wiring an
/// explicit `Binding<Section?>` through an ObservableObject, List's row hit
/// testing inside NavigationSplitView's sidebar column refused to fire.
/// Buttons are foolproof: a tap calls our closure, period.
struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var controller: SettingsWindowController

    enum Section: String, CaseIterable, Identifiable, Hashable {
        case accounts, bindings, mcps, skills, diagnostics, general, about

        var id: String { rawValue }

        var title: String {
            switch self {
            case .accounts:    "Accounts"
            case .bindings:    "Repo Bindings"
            case .mcps:        "MCPs"
            case .skills:      "Skills"
            case .diagnostics: "Diagnostics"
            case .general:     "General"
            case .about:       "About"
            }
        }

        var systemImage: String {
            switch self {
            case .accounts:    "person.2"
            case .bindings:    "link"
            case .mcps:        "server.rack"
            case .skills:      "sparkles"
            case .diagnostics: "stethoscope"
            case .general:     "gearshape"
            case .about:       "info.circle"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            detail
                .navigationSplitViewColumnWidth(min: 420, ideal: 460)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 640, minHeight: 460)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Section.allCases) { section in
                SidebarRow(
                    section: section,
                    isActive: (controller.selection ?? .accounts) == section,
                    badge: section == .diagnostics ? viewModel.diagnosticsIssueCount : 0,
                    onTap: { controller.selection = section }
                )
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var detail: some View {
        switch controller.selection ?? .accounts {
        case .accounts: AccountsView(viewModel: viewModel)
        case .bindings: BindingsView(viewModel: viewModel)
        case .mcps:        McpsView(viewModel: viewModel)
        case .skills:      SkillsView(viewModel: viewModel)
        case .diagnostics: DiagnosticsView(viewModel: viewModel)
        case .general:     GeneralSettingsView(viewModel: viewModel)
        case .about:       AboutView()
        }
    }
}

// MARK: - Sidebar row

private struct SidebarRow: View {
    let section: SettingsView.Section
    let isActive: Bool
    var badge: Int = 0
    let onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: section.systemImage)
                    .frame(width: 18, alignment: .center)
                    .foregroundStyle(isActive ? Color.white : Color.primary)
                Text(section.title)
                    .font(.system(size: 13))
                    .foregroundStyle(isActive ? Color.white : Color.primary)
                Spacer(minLength: 0)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.red))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var background: some View {
        if isActive {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.accentColor)
        } else if hovering {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.08))
        } else {
            Color.clear
        }
    }
}
