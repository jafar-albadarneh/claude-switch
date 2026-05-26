import AppKit
import Combine
import ClaudeSwitchCore

/// Backing state for `BindingsView`. Reads/writes through `BindingsStore` and
/// `ProfileStore` so the SwiftUI window stays a thin presenter.
@MainActor
final class BindingsViewModel: ObservableObject {
    @Published private(set) var bindings: [RepoBinding] = []
    @Published private(set) var profiles: [Profile] = []
    @Published var shellIntegrationInstalled: Bool = false

    private let bindingsStore: BindingsStore
    private let profileStore: ProfileStore

    init(env: AppEnvironment) {
        self.bindingsStore = BindingsStore(paths: env.paths)
        self.profileStore = env.store
        reload()
    }

    func reload() {
        bindings = (try? bindingsStore.load()) ?? []
        profiles = (try? profileStore.allProfiles()) ?? []
        shellIntegrationInstalled = ShellIntegrationManager.isInstalled()
    }

    func add(path: String, profileID: String, label: String? = nil) {
        try? bindingsStore.add(RepoBinding(
            prefix: path, profileID: profileID, label: label))
        reload()
    }

    func remove(prefix: String) {
        try? bindingsStore.remove(prefix: prefix)
        reload()
    }

    func setProfile(forPrefix prefix: String, profileID: String) {
        guard var existing = bindings.first(where: { $0.prefix == prefix }) else { return }
        existing.profileID = profileID
        try? bindingsStore.add(existing)
        reload()
    }

    func setLabel(forPrefix prefix: String, label: String?) {
        guard var existing = bindings.first(where: { $0.prefix == prefix }) else { return }
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        existing.label = (trimmed?.isEmpty ?? true) ? nil : trimmed
        try? bindingsStore.add(existing)
        reload()
    }

    func toggleShellIntegration() {
        let alreadyInstalled = ShellIntegrationManager.isInstalled()
        let (output, exit) = ShellIntegrationManager.runCLI(
            alreadyInstalled ? "uninstall" : "install")
        let alert = NSAlert()
        if exit == 0 {
            alert.messageText = alreadyInstalled
                ? "Shell integration removed"
                : "Shell integration installed"
            alert.informativeText = output.isEmpty
                ? "Done."
                : output + (alreadyInstalled
                    ? ""
                    : "\n\nReopen your terminals to activate.")
        } else {
            alert.alertStyle = .warning
            alert.messageText = "Couldn't update shell integration"
            alert.informativeText = output.isEmpty ? "Exit code \(exit)." : output
        }
        alert.runModal()
        reload()
    }

    var cliPath: String { ShellIntegrationManager.bundledCLIPath().path }
}

/// Avoids the `SwiftUI.Binding` vs `ClaudeSwitchCore.Binding` name collision
/// inside SwiftUI files without renaming the Core type.
typealias RepoBinding = ClaudeSwitchCore.Binding
