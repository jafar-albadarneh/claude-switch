import AppKit
import Combine
import ClaudeSwitchCore

/// Single backing store for every Settings section. Owns the action methods
/// that used to live on StatusBarController — switch, add, remove, rename,
/// unmanage, adopt, launch-at-login, shell integration, diagnostic log,
/// reveal — so the SwiftUI views stay thin presenters and the menu bar
/// dropdown can shrink to just switch + add + open settings + quit.
@MainActor
final class SettingsViewModel: ObservableObject {

    // MARK: - Published state

    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var bindings: [RepoBinding] = []
    @Published private(set) var activeProfileID: String?
    @Published private(set) var quotaCache: [String: UsageQuota] = [:]
    @Published private(set) var shellIntegrationInstalled: Bool = false
    @Published private(set) var launchAtLoginEnabled: Bool = false
    /// True while `addAccount` is mid-flight (drives the progress panel and
    /// disables UI that would touch the same world).
    @Published private(set) var isBusy: Bool = false

    // MARK: - MCP & Skills inspection state
    // Shared by the MCPs and Skills tabs. `inspectedProfileID` is which account
    // those tabs are looking at (reset to active on reload); the rest is the
    // loaded/loading state for each tab. Methods live in
    // SettingsViewModel+McpsSkills.swift.

    @Published var inspectedProfileID: String?
    @Published var mcpScope: McpScope = .user
    @Published var mcpServers: [McpServerEntry] = []
    @Published var mcpProjects: [ProjectRef] = []
    @Published var mcpLoadState: TabLoadState = .idle
    @Published var skillGroups: [SkillGroupItem] = []
    @Published var skillsLoadState: TabLoadState = .idle
    /// Bumped by `reload()`; folded into the `.task(id:)` keys so reopening the
    /// Settings window re-reads MCP/skill files even though the hosting view is
    /// never deallocated.
    @Published var reloadCounter: Int = 0

    // MARK: - Diagnostics
    @Published var diagnostics: [DiagnosticItem] = []
    @Published var diagnosticsLoadState: TabLoadState = .idle
    /// Count of warning+failure checks, drives the sidebar badge.
    var diagnosticsIssueCount: Int {
        diagnostics.filter { $0.severity != .ok }.count
    }

    // MARK: - Stores

    let env: AppEnvironment
    private let bindingsStore: BindingsStore
    private var progressPanel: NSPanel?
    /// Invoked on every successful state mutation that requires the menu to
    /// rebuild. StatusBarController sets this on init.
    var onChange: (() -> Void)?

    init(env: AppEnvironment) {
        self.env = env
        self.bindingsStore = BindingsStore(paths: env.paths)
        reload()
        refreshActiveQuotaInBackground()
    }

    // MARK: - Reload

    func reload() {
        // Backfill identity fields (plan label, display name, org) from each
        // profile's stored claude.json. Cheap, and fixes profiles captured
        // before the parser knew about organizationRateLimitTier / claude_max.
        try? env.store.refreshAllMetadataFromStoredSnapshots()
        profiles = (try? env.store.allProfiles()) ?? []
        bindings = (try? bindingsStore.load()) ?? []
        activeProfileID = (try? env.store.activeProfileID()) ?? nil
        shellIntegrationInstalled = ShellIntegrationManager.isInstalled()
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
        // Point the MCP/Skills tabs at the active account on (re)open, and when
        // the previously-inspected profile no longer exists.
        if inspectedProfileID == nil
            || !profiles.contains(where: { $0.id == inspectedProfileID }) {
            inspectedProfileID = activeProfileID ?? profiles.first?.id
        }
        reloadCounter &+= 1
        onChange?()
        // Refresh diagnostics in the background so the sidebar badge is current
        // whenever the window (re)opens.
        Task { await runDiagnostics() }
    }

    var activeProfile: Profile? {
        guard let id = activeProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    // MARK: - Switch

    func attemptSwitch(to profileID: String) {
        do {
            try env.engine.switchTo(profileID: profileID, force: false)
            reload()
            refreshActiveQuotaInBackground()
        } catch SwitchError.claudeRunning {
            confirmAndForceSwitch(to: profileID)
        } catch {
            presentError(error)
        }
    }

    private func confirmAndForceSwitch(to profileID: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "A Claude Code session is running."
        alert.informativeText =
            "Switching now is leaky: any active session will adopt the new account on " +
            "its next request. Close Claude Code first for a clean switch."
        alert.addButton(withTitle: "Switch Anyway")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            do {
                try env.engine.switchTo(profileID: profileID, force: true)
                reload()
                refreshActiveQuotaInBackground()
            } catch {
                presentError(error)
            }
        }
    }

    // MARK: - Add account

    func addAccount() {
        NSApp.activate(ignoringOtherApps: true)
        let intro = NSAlert()
        intro.messageText = "Add a Claude account"
        intro.informativeText =
            "Claude Switch will create a fresh profile slot, then ask Claude Code to " +
            "open your browser for sign-in. Close any other running Claude Code " +
            "sessions first."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        field.placeholderString = "Email (optional pre-fill)"
        intro.accessoryView = field
        intro.addButton(withTitle: "Continue")
        intro.addButton(withTitle: "Cancel")
        guard intro.runModal() == .alertFirstButtonReturn else { return }
        let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let email: String? = typed.isEmpty ? nil : typed

        beginBusy(message:
            "Sign in to Claude in your browser. The new account is captured when sign-in finishes.")
        let flow = env.addAccount
        Task.detached { [weak self] in
            let result = Result { try flow.addAccount(email: email) }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.endBusy()
                self.reload()
                switch result {
                case .success(let profile):
                    self.refreshActiveQuotaInBackground()
                    let done = NSAlert()
                    done.messageText = "Added \(profile.emailAddress)"
                    done.informativeText =
                        "Profile is now active. Click any row anytime to switch.\n\n" +
                        "If the very first `claude` you run in a terminal asks you to " +
                        "sign in again, complete it once. After that, all switches are " +
                        "seamless."
                    done.runModal()
                case .failure(let err):
                    self.presentAddAccountError(err)
                }
            }
        }
    }

    // MARK: - Remove

    func removeProfile(_ profile: Profile) {
        NSApp.activate(ignoringOtherApps: true)
        let confirm = NSAlert()
        confirm.alertStyle = .warning
        confirm.messageText = "Remove \(profile.shownName)?"
        confirm.informativeText = (profile.id == activeProfileID)
            ? "This is the active account. Removing it signs you out and deletes the " +
              "profile directory. You'll need to sign in to Claude again to use it."
            : "This permanently deletes the profile directory and its Keychain backup."
        confirm.addButton(withTitle: "Remove")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        attemptRemove(id: profile.id, force: false)
    }

    private func attemptRemove(id: String, force: Bool) {
        do {
            try env.engine.removeProfile(id: id, force: force)
            reload()
        } catch SwitchError.claudeRunning {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "A Claude Code session is running."
            alert.informativeText = "Removing the active account will pull the rug out from under it."
            alert.addButton(withTitle: "Remove Anyway")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                attemptRemove(id: id, force: true)
            }
        } catch {
            presentError(error)
        }
    }

    // MARK: - Rename

    func renameProfile(_ profile: Profile) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Rename \(profile.shownName)"
        alert.informativeText =
            "Type a short label, or leave blank to clear any custom name and fall " +
            "back to Claude's display name or email."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        field.placeholderString = "New label (blank to clear)"
        field.stringValue = profile.customName ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            var updated = try env.store.load(id: profile.id)
            updated.customName = trimmed.isEmpty ? nil : trimmed
            try env.store.save(updated)
            reload()
        } catch {
            presentError(error)
        }
    }

    // MARK: - Stop managing (unmanage)

    func unmanage(_ profile: Profile) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Stop managing \(profile.shownName)?"
        alert.informativeText =
            "Claude Switch will move this account's data back to ~/.claude as a " +
            "regular directory and stop tracking it. You'll stay signed in. Re-adopt " +
            "later if you want to manage it again."
        alert.addButton(withTitle: "Stop Managing")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        attemptUnmanage(id: profile.id, force: false)
    }

    private func attemptUnmanage(id: String, force: Bool) {
        do {
            try env.engine.unmanage(profileID: id, force: force)
            reload()
        } catch SwitchError.claudeRunning {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "A Claude Code session is running."
            alert.informativeText = "Moving ~/.claude while a session is open is risky."
            alert.addButton(withTitle: "Stop Managing Anyway")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                attemptUnmanage(id: id, force: true)
            }
        } catch {
            presentError(error)
        }
    }

    // MARK: - Adopt

    func adoptCurrentClaudeAccount() {
        NSApp.activate(ignoringOtherApps: true)
        let confirm = NSAlert()
        confirm.messageText = "Adopt your current Claude account?"
        confirm.informativeText =
            "Claude Switch will move ~/.claude into a profile directory and replace " +
            "~/.claude with a symlink. Close Claude Code before continuing."
        confirm.addButton(withTitle: "Adopt")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        do {
            if let profile = try env.migrator.migrateCurrentAccountIfNeeded() {
                reload()
                refreshActiveQuotaInBackground()
                let done = NSAlert()
                done.messageText = "Adopted \(profile.emailAddress)"
                done.informativeText =
                    "Your existing setup is now Profile 1. The Keychain may prompt " +
                    "for access on the first switch; click Always Allow."
                done.runModal()
            } else {
                let none = NSAlert()
                none.messageText = "Nothing to adopt"
                none.informativeText =
                    "Either you are not logged into Claude Code, the credentials are " +
                    "missing, or an account is already active in Claude Switch."
                none.runModal()
            }
        } catch {
            presentError(error)
        }
    }

    // MARK: - Bindings

    func addBinding(path: String, profileID: String, label: String? = nil) {
        try? bindingsStore.add(RepoBinding(
            prefix: path, profileID: profileID, label: label))
        reload()
    }

    func removeBinding(prefix: String) {
        try? bindingsStore.remove(prefix: prefix)
        reload()
    }

    func setBindingProfile(forPrefix prefix: String, profileID: String) {
        guard var existing = bindings.first(where: { $0.prefix == prefix }) else { return }
        existing.profileID = profileID
        try? bindingsStore.add(existing)
        reload()
    }

    // MARK: - Launch at Login

    func toggleLaunchAtLogin() {
        do {
            try LaunchAtLogin.setEnabled(!LaunchAtLogin.isEnabled)
            reload()
        } catch {
            presentError(error)
        }
    }

    // MARK: - Shell integration

    func toggleShellIntegration() {
        let alreadyInstalled = ShellIntegrationManager.isInstalled()
        let (output, exit) = ShellIntegrationManager.runCLI(
            alreadyInstalled ? "uninstall" : "install")
        NSApp.activate(ignoringOtherApps: true)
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

    // MARK: - Reveal helpers

    var cliPath: String { ShellIntegrationManager.bundledCLIPath().path }

    func revealCLI() {
        NSWorkspace.shared.activateFileViewerSelecting(
            [URL(fileURLWithPath: cliPath)])
    }

    func revealProfilesInFinder() {
        let url = env.paths.switchRoot
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(url)
    }

    func openDiagnosticLog() {
        let url = URL(fileURLWithPath: env.diagnosticLog.path)
        if !FileManager.default.fileExists(atPath: url.path) {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "No diagnostic log yet"
            alert.informativeText =
                "The log is written during add-account. Try adding an account, then come back."
            alert.runModal()
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Quota refresh

    func refreshActiveQuotaInBackground() {
        guard let activeID = activeProfileID,
              let profile = profiles.first(where: { $0.id == activeID })
        else { return }
        let service = profile.keychainBackupService
        let remote = env.remoteUsage
        Task.detached { [weak self] in
            let quota = try? await remote.quota(forKeychainService: service)
            await MainActor.run { [weak self] in
                guard let self = self, let quota = quota else { return }
                self.quotaCache[activeID] = quota
                self.onChange?()
            }
        }
    }

    // MARK: - Busy + progress panel (used by addAccount)

    private func beginBusy(message: String) {
        isBusy = true
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 110),
            styleMask: [.titled],
            backing: .buffered, defer: false)
        panel.title = "Adding account"
        panel.isFloatingPanel = true
        panel.level = .floating
        let content = panel.contentView!
        let spinner = NSProgressIndicator(frame: NSRect(x: 16, y: 38, width: 20, height: 20))
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        content.addSubview(spinner)
        let label = NSTextField(labelWithString: message)
        label.frame = NSRect(x: 48, y: 12, width: 316, height: 72)
        label.font = NSFont.systemFont(ofSize: 12)
        label.maximumNumberOfLines = 4
        label.preferredMaxLayoutWidth = 316
        content.addSubview(label)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        progressPanel = panel
        onChange?()
    }

    private func endBusy() {
        progressPanel?.close()
        progressPanel = nil
        isBusy = false
        onChange?()
    }

    // MARK: - Errors

    func presentError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Claude Switch ran into a problem."
        alert.informativeText = String(describing: error)
        alert.runModal()
    }

    private func presentAddAccountError(_ error: Error) {
        if case let AddAccountError.duplicateAccount(_, email) = error {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Signed in as \(email) again."
            alert.informativeText =
                "Your browser kept the previous Claude.ai session active, so the " +
                "OAuth flow returned the same account that's already a profile " +
                "here. To add a different account, sign out at claude.ai/logout " +
                "(or open a private browsing window) and try Add account again."
            alert.runModal()
            return
        }
        presentError(error)
    }
}

/// Local alias so SwiftUI files can keep using `Binding` for SwiftUI's
/// wrapper without ambiguity against `ClaudeSwitchCore.Binding`.
typealias RepoBinding = ClaudeSwitchCore.Binding
