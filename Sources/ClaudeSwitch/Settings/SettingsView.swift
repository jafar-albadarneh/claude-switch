import SwiftUI
import ClaudeSwitchCore

/// Root of the Settings window. Sidebar + content using NavigationSplitView,
/// styled in the same vein as macOS System Settings. The selected section
/// drives the detail pane and the window's subtitle.
struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    // Qualified because `import ClaudeSwitchCore` brings our own `Binding` type
    // into scope and shadows SwiftUI's property wrapper otherwise.
    @SwiftUI.Binding var selection: Section

    init(viewModel: SettingsViewModel, selection: SwiftUI.Binding<Section>) {
        self.viewModel = viewModel
        self._selection = selection
    }

    enum Section: String, CaseIterable, Identifiable, Hashable {
        case accounts, bindings, general, about

        var id: String { rawValue }

        var title: String {
            switch self {
            case .accounts: "Accounts"
            case .bindings: "Repo Bindings"
            case .general:  "General"
            case .about:    "About"
            }
        }

        var systemImage: String {
            switch self {
            case .accounts: "person.2"
            case .bindings: "link"
            case .general:  "gearshape"
            case .about:    "info.circle"
            }
        }
    }

    var body: some View {
        // SwiftUI's List wants a Binding<SelectionValue?>. We hand a Section?
        // projection of $selection so a nil "deselect" snaps back to .accounts
        // instead of leaving the detail pane empty.
        let projected = _selection
        let optionalSelection = SwiftUI.Binding<Section?>(
            get: { projected.wrappedValue },
            set: { projected.wrappedValue = $0 ?? .accounts }
        )
        NavigationSplitView {
            List(Section.allCases, selection: optionalSelection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section as Section?)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
        } detail: {
            detail
                .navigationSplitViewColumnWidth(min: 420, ideal: 460)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 640, minHeight: 460)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .accounts: AccountsView(viewModel: viewModel)
        case .bindings: BindingsView(viewModel: viewModel)
        case .general:  GeneralSettingsView(viewModel: viewModel)
        case .about:    AboutView()
        }
    }
}
