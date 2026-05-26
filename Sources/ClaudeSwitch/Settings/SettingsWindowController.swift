import AppKit
import SwiftUI
import Combine
import ClaudeSwitchCore

/// Lazy-created NSWindow that hosts the tabbed Settings UI. Bridges a
/// SwiftUI selection binding to NSWindow.subtitle so the title bar reads
/// "Claude Switch — Accounts" / "Claude Switch — Repo Bindings" etc.
@MainActor
final class SettingsWindowController: ObservableObject {
    let viewModel: SettingsViewModel
    @Published var selection: SettingsView.Section = .accounts
    private var window: NSWindow?
    private var selectionSubscription: AnyCancellable?

    init(env: AppEnvironment) {
        self.viewModel = SettingsViewModel(env: env)
    }

    /// Lets the menu open Settings directly into a specific section.
    func showWindow(section: SettingsView.Section? = nil) {
        viewModel.reload()
        if let section { selection = section }
        if let window = window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil as Any?)
            return
        }
        let selectionBinding = Binding<SettingsView.Section>(
            get: { [weak self] in self?.selection ?? .accounts },
            set: { [weak self] new in self?.selection = new }
        )
        let hosting = NSHostingController(
            rootView: SettingsView(viewModel: viewModel,
                                   selection: selectionBinding))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Claude Switch"
        window.subtitle = selection.title
        let mask: NSWindow.StyleMask = [.titled, .closable, .resizable]
        window.styleMask = mask
        window.setContentSize(NSSize(width: 720, height: 480))
        window.center()
        window.isReleasedWhenClosed = false
        self.window = window
        selectionSubscription = $selection.sink { [weak window] new in
            window?.subtitle = new.title
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil as Any?)
    }
}
