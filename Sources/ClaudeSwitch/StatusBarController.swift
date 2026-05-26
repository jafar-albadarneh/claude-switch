import AppKit
import ClaudeSwitchCore

/// Owns the menu bar status item and its dropdown. Builds the menu from real
/// profiles, runs switches through `SwitchEngine`, and surfaces guards and
/// errors as alerts.
@MainActor
final class StatusBarController: NSObject {
    private let env: AppEnvironment
    private let statusItem: NSStatusItem
    /// True while a long-running flow (currently: add account) is in progress.
    /// We disable other entry points so the user cannot trigger a concurrent
    /// mutation of `~/.claude` while we are swapping it for a fresh login.
    private var isBusy = false
    private var progressPanel: NSPanel?
    /// Last-seen live quota per profile id, populated asynchronously by
    /// `refreshActiveQuotaInBackground` after a switch / add / launch.
    private var quotaCache: [String: UsageQuota] = [:]
    private let settingsWindow: SettingsWindowController

    init(env: AppEnvironment) {
        self.env = env
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        settingsWindow = SettingsWindowController(env: env)
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "arrow.left.arrow.right.circle.fill",
                accessibilityDescription: "Claude Switch")
            button.imagePosition = .imageOnly
        }
        rebuildMenu()
        refreshActiveQuotaInBackground()
    }

    /// Hits Anthropic's `/api/oauth/usage` for the active account on a
    /// background task, then triggers a menu rebuild so the row picks up
    /// the freshly-cached quota. Best-effort: failures are silent.
    private func refreshActiveQuotaInBackground() {
        guard let activeID = (try? env.store.activeProfileID()) ?? nil,
              let profile = try? env.store.load(id: activeID) else { return }
        let service = profile.keychainBackupService
        let remote = env.remoteUsage
        Task.detached { [weak self] in
            let quota = try? await remote.quota(forKeychainService: service)
            await MainActor.run { [weak self] in
                guard let self = self, let quota = quota else { return }
                self.quotaCache[activeID] = quota
                self.rebuildMenu()
            }
        }
    }

    // MARK: - Menu

    func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "Claude Switch", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let profiles = (try? env.store.allProfiles()) ?? []
        let activeID = (try? env.store.activeProfileID()) ?? nil

        if profiles.isEmpty {
            let none = NSMenuItem(title: "No accounts captured yet", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            for profile in profiles {
                let item = NSMenuItem(
                    title: profile.shownName,
                    action: #selector(profileClicked(_:)),
                    keyEquivalent: "")
                item.target = self
                item.representedObject = profile.id
                item.state = (profile.id == activeID) ? .on : .off
                item.attributedTitle = makeProfileTitle(profile)
                item.image = AvatarImage.make(
                    initials: profile.initials, hex: profile.avatarColorHex)
                item.isEnabled = !isBusy
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())

        if isBusy {
            let busy = NSMenuItem(title: "Adding account…", action: nil, keyEquivalent: "")
            busy.isEnabled = false
            menu.addItem(busy)
        } else if activeID == nil {
            let adopt = NSMenuItem(
                title: "Adopt current Claude account…",
                action: #selector(adoptClicked), keyEquivalent: "")
            adopt.target = self
            menu.addItem(adopt)
        }

        let add = NSMenuItem(
            title: "Add account…", action: #selector(addClicked), keyEquivalent: "")
        add.target = self
        add.isEnabled = !isBusy
        menu.addItem(add)

        let remove = NSMenuItem(
            title: "Remove account…", action: #selector(removeClicked),
            keyEquivalent: "")
        remove.target = self
        remove.isEnabled = !isBusy && !profiles.isEmpty
        menu.addItem(remove)

        let rename = NSMenuItem(
            title: "Rename account…", action: #selector(renameClicked),
            keyEquivalent: "")
        rename.target = self
        rename.isEnabled = !isBusy && !profiles.isEmpty
        menu.addItem(rename)

        let unmanage = NSMenuItem(
            title: "Stop managing this account…",
            action: #selector(unmanageClicked), keyEquivalent: "")
        unmanage.target = self
        unmanage.isEnabled = !isBusy && activeID != nil
        unmanage.toolTip =
            "Move the active account's data back to ~/.claude as a regular directory " +
            "and stop tracking it in Claude Switch."
        menu.addItem(unmanage)

        menu.addItem(.separator())

        let bindings = NSMenuItem(
            title: "Manage Repo Bindings…",
            action: #selector(showBindingsWindow), keyEquivalent: "")
        bindings.target = self
        menu.addItem(bindings)

        menu.addItem(.separator())

        let reveal = NSMenuItem(
            title: "Reveal Profiles in Finder", action: #selector(revealClicked),
            keyEquivalent: "")
        reveal.target = self
        menu.addItem(reveal)

        let showLog = NSMenuItem(
            title: "Show Diagnostic Log", action: #selector(showLogClicked),
            keyEquivalent: "")
        showLog.target = self
        menu.addItem(showLog)

        let launch = NSMenuItem(
            title: "Launch at Login", action: #selector(toggleLaunchAtLogin),
            keyEquivalent: "")
        launch.target = self
        launch.state = LaunchAtLogin.isEnabled ? .on : .off
        menu.addItem(launch)

        let shellHook = NSMenuItem(
            title: "Install Shell Integration",
            action: #selector(toggleShellIntegration), keyEquivalent: "")
        shellHook.target = self
        shellHook.state = ShellIntegrationManager.isInstalled() ? .on : .off
        shellHook.toolTip =
            "Writes a chpwd hook into your shellrc so cd into a bound folder " +
            "switches Claude Switch automatically. Symlinks the bundled CLI " +
            "into ~/.local/bin/."
        menu.addItem(shellHook)

        let cliLocation = NSMenuItem(
            title: "Show CLI Location",
            action: #selector(showCLILocation), keyEquivalent: "")
        cliLocation.target = self
        menu.addItem(cliLocation)

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit Claude Switch",
            action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        statusItem.menu = menu
    }

    private func makeProfileTitle(_ profile: Profile) -> NSAttributedString {
        let main = profile.shownName
        let parts: [String] = {
            var s = [profile.emailAddress]
            if let plan = profile.planLabel, !plan.isEmpty { s.append(plan) }
            if let quota = quotaCache[profile.id] {
                s.append("5h \(Self.percent(quota.fiveHourUtilization))")
                s.append("7d \(Self.percent(quota.sevenDayUtilization))")
            }
            if let summary = env.usage.summary(forProfileID: profile.id),
               summary.totalSessions > 0 {
                s.append(
                    "\(Self.compact(summary.totalMessages)) msgs · " +
                    "\(summary.totalSessions) sessions")
            }
            return s
        }()
        let attr = NSMutableAttributedString()
        attr.append(NSAttributedString(string: "\(main)\n", attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.labelColor,
        ]))
        attr.append(NSAttributedString(string: parts.joined(separator: " · "), attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        return attr
    }

    /// Tailscale-style compact: 12345 -> "12.3k", 1234567 -> "1.2M".
    private static func compact(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
        return "\(n)"
    }

    /// Quota utilization (already a percentage from the API) formatted compactly.
    private static func percent(_ v: Double) -> String {
        if v <= 0 { return "0%" }
        if v >= 10 { return "\(Int(v.rounded()))%" }
        return String(format: "%.1f%%", v)
    }

    // MARK: - Actions

    @objc private func profileClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        attemptSwitch(to: id, force: false)
    }

    private func attemptSwitch(to id: String, force: Bool) {
        do {
            try env.engine.switchTo(profileID: id, force: force)
            rebuildMenu()
            refreshActiveQuotaInBackground()
        } catch SwitchError.claudeRunning {
            confirmAndForceSwitch(to: id)
        } catch {
            presentError(error)
        }
    }

    private func confirmAndForceSwitch(to id: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "A Claude Code session is running."
        alert.informativeText =
            "Switching now is leaky: any active session will adopt the new account on its " +
            "next request. Close Claude Code first for a clean switch."
        alert.addButton(withTitle: "Switch Anyway")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            attemptSwitch(to: id, force: true)
        }
    }

    @objc private func adoptClicked() {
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
                rebuildMenu()
                refreshActiveQuotaInBackground()
                let done = NSAlert()
                done.messageText = "Adopted \(profile.emailAddress)"
                done.informativeText =
                    "Your existing setup is now Profile 1. The Keychain may prompt for " +
                    "access on the first switch; click Always Allow."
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

    @objc private func addClicked() {
        NSApp.activate(ignoringOtherApps: true)

        let intro = NSAlert()
        intro.messageText = "Add a Claude account"
        intro.informativeText =
            "Claude Switch will create a fresh profile slot, then ask Claude Code to open " +
            "your browser for sign-in. Close any other running Claude Code sessions first."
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
                self.rebuildMenu()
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

    /// Translates AddAccountFlow's domain errors into a friendlier alert,
    /// falling back to the generic error presenter for anything else.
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

    private func beginBusy(message: String) {
        isBusy = true
        rebuildMenu()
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
    }

    private func endBusy() {
        progressPanel?.close()
        progressPanel = nil
        isBusy = false
    }

    @objc private func removeClicked() {
        let profiles = (try? env.store.allProfiles()) ?? []
        guard !profiles.isEmpty else { return }
        let activeID = (try? env.store.activeProfileID()) ?? nil

        NSApp.activate(ignoringOtherApps: true)

        let picker = NSAlert()
        picker.messageText = "Remove which account?"
        picker.informativeText =
            "This deletes the saved profile and its Keychain backup. Conversation " +
            "history, projects, and any plugins/skills isolated under that account " +
            "are removed too. This cannot be undone."
        let popup = NSPopUpButton(
            frame: NSRect(x: 0, y: 0, width: 280, height: 26),
            pullsDown: false)
        for profile in profiles {
            let suffix = (profile.id == activeID) ? "  (active)" : ""
            let label = profile.shownName + suffix
            popup.addItem(withTitle: label)
            popup.lastItem?.representedObject = profile.id
        }
        picker.accessoryView = popup
        picker.addButton(withTitle: "Continue…")
        picker.addButton(withTitle: "Cancel")
        guard picker.runModal() == .alertFirstButtonReturn else { return }
        guard let id = popup.selectedItem?.representedObject as? String else { return }
        let chosenLabel = popup.selectedItem!.title

        let confirm = NSAlert()
        confirm.alertStyle = .warning
        confirm.messageText = "Remove \(chosenLabel)?"
        confirm.informativeText = (id == activeID)
            ? "This is the active account. Removing it signs you out and deletes the " +
              "profile directory. You'll need to sign in to Claude again to use it."
            : "This permanently deletes the profile directory and its Keychain backup."
        confirm.addButton(withTitle: "Remove")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        attemptRemove(id: id, force: false)
    }

    private func attemptRemove(id: String, force: Bool) {
        do {
            try env.engine.removeProfile(id: id, force: force)
            rebuildMenu()
        } catch SwitchError.claudeRunning {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "A Claude Code session is running."
            alert.informativeText =
                "Removing the active account will pull the rug out from under it."
            alert.addButton(withTitle: "Remove Anyway")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                attemptRemove(id: id, force: true)
            }
        } catch {
            presentError(error)
        }
    }

    @objc private func renameClicked() {
        let profiles = (try? env.store.allProfiles()) ?? []
        guard !profiles.isEmpty else { return }

        NSApp.activate(ignoringOtherApps: true)
        let picker = NSAlert()
        picker.messageText = "Rename a Claude account"
        picker.informativeText =
            "Pick an account, then type a short label. Leave blank to clear any custom " +
            "name and fall back to Claude's display name or email."
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
        let popup = NSPopUpButton(
            frame: NSRect(x: 0, y: 30, width: 300, height: 26), pullsDown: false)
        for profile in profiles {
            popup.addItem(withTitle: profile.shownName)
            popup.lastItem?.representedObject = profile.id
        }
        container.addSubview(popup)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "New label (blank to clear)"
        if let firstID = popup.itemArray.first?.representedObject as? String,
           let p = profiles.first(where: { $0.id == firstID }) {
            field.stringValue = p.customName ?? ""
        }
        container.addSubview(field)
        picker.accessoryView = container
        picker.addButton(withTitle: "Save")
        picker.addButton(withTitle: "Cancel")

        guard picker.runModal() == .alertFirstButtonReturn else { return }
        guard let id = popup.selectedItem?.representedObject as? String else { return }
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            var profile = try env.store.load(id: id)
            profile.customName = trimmed.isEmpty ? nil : trimmed
            try env.store.save(profile)
            rebuildMenu()
        } catch {
            presentError(error)
        }
    }

    @objc private func unmanageClicked() {
        guard let activeID = (try? env.store.activeProfileID()) ?? nil else { return }
        let label: String = {
            if let p = try? env.store.load(id: activeID) {
                return p.shownName
            }
            return activeID
        }()

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Stop managing \(label)?"
        alert.informativeText =
            "Claude Switch will move this account's data back to ~/.claude as a regular " +
            "directory and stop tracking it. You'll stay signed in. Re-adopt later if " +
            "you want to manage it again."
        alert.addButton(withTitle: "Stop Managing")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        attemptUnmanage(id: activeID, force: false)
    }

    private func attemptUnmanage(id: String, force: Bool) {
        do {
            try env.engine.unmanage(profileID: id, force: force)
            rebuildMenu()
        } catch SwitchError.claudeRunning {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "A Claude Code session is running."
            alert.informativeText =
                "Moving ~/.claude while a session is open is risky."
            alert.addButton(withTitle: "Stop Managing Anyway")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                attemptUnmanage(id: id, force: true)
            }
        } catch {
            presentError(error)
        }
    }

    @objc private func showBindingsWindow() {
        settingsWindow.showWindow()
    }

    @objc private func toggleShellIntegration() {
        let alreadyInstalled = ShellIntegrationManager.isInstalled()
        let subcommand = alreadyInstalled ? "uninstall" : "install"
        let (output, exit) = ShellIntegrationManager.runCLI(subcommand)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if exit == 0 {
            alert.alertStyle = .informational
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
            alert.messageText = "Couldn't \(subcommand) shell integration"
            alert.informativeText = output.isEmpty
                ? "Exit code \(exit)."
                : output
        }
        alert.runModal()
        rebuildMenu()
    }

    @objc private func showCLILocation() {
        let path = ShellIntegrationManager.bundledCLIPath().path
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "claude-switch CLI"
        alert.informativeText = path
        alert.addButton(withTitle: "Reveal in Finder")
        alert.addButton(withTitle: "Copy Path")
        alert.addButton(withTitle: "Close")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting(
                [URL(fileURLWithPath: path)])
        } else if response == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            try LaunchAtLogin.setEnabled(!LaunchAtLogin.isEnabled)
            rebuildMenu()
        } catch {
            presentError(error)
        }
    }

    @objc private func showLogClicked() {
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

    @objc private func revealClicked() {
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(
            atPath: env.paths.switchRoot.path, isDirectory: &isDir) {
            try? FileManager.default.createDirectory(
                at: env.paths.switchRoot, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(env.paths.switchRoot)
    }

    private func presentError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Claude Switch ran into a problem."
        alert.informativeText = String(describing: error)
        alert.runModal()
    }
}
