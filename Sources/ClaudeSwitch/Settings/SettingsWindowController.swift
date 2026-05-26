import AppKit
import SwiftUI
import ClaudeSwitchCore

/// Lazy-created NSWindow that hosts the tabbed Settings UI. StatusBarController
/// holds a strong reference so the same window is reused across opens. The root
/// SwiftUI view is currently `BindingsView`; the next commit swaps it for
/// `SettingsView` once the sidebar shell exists.
@MainActor
final class SettingsWindowController {
    let viewModel: SettingsViewModel
    private var window: NSWindow?

    init(env: AppEnvironment) {
        self.viewModel = SettingsViewModel(env: env)
    }

    func showWindow() {
        viewModel.reload()
        if let window = window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(
            rootView: BindingsView(viewModel: viewModel))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Claude Switch"
        window.subtitle = "Repo Bindings"
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 640, height: 460))
        window.center()
        window.isReleasedWhenClosed = false
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
