import AppKit
import SwiftUI
import ClaudeSwitchCore

/// Lazy-created NSWindow that hosts `BindingsView`. StatusBarController holds
/// a strong reference so the same window is reused across opens (faster, and
/// the user gets back wherever they had scrolled).
@MainActor
final class BindingsWindowController {
    private let viewModel: BindingsViewModel
    private var window: NSWindow?

    init(env: AppEnvironment) {
        self.viewModel = BindingsViewModel(env: env)
    }

    func showWindow() {
        viewModel.reload()
        if let window = window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(rootView: BindingsView(viewModel: viewModel))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Repo Bindings"
        window.subtitle = "Per-repo Claude account routing"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.setContentSize(NSSize(width: 560, height: 440))
        window.center()
        window.isReleasedWhenClosed = false
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
