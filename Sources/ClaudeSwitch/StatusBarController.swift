import AppKit
import ClaudeSwitchCore

/// Slim menu bar dropdown. After the Settings window came online, the menu's
/// only jobs are: header, profile rows (click to switch), Add account, open
/// Settings, Quit. Everything else lives in the Settings window's tabs and is
/// reachable via Settings… below.
@MainActor
final class StatusBarController: NSObject {
    private let env: AppEnvironment
    private let statusItem: NSStatusItem
    private let settingsWindow: SettingsWindowController
    private var viewModel: SettingsViewModel { settingsWindow.viewModel }

    init(env: AppEnvironment) {
        self.env = env
        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength)
        settingsWindow = SettingsWindowController(env: env)
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "arrow.left.arrow.right.circle.fill",
                accessibilityDescription: "Claude Switch")
            button.imagePosition = .imageOnly
        }
        // The ViewModel is the source of truth; any action that mutates state
        // triggers onChange, which rebuilds the menu so checkmarks and row
        // subtitles stay in sync without us tracking it here.
        viewModel.onChange = { [weak self] in self?.rebuildMenu() }
        rebuildMenu()
    }

    // MARK: - Menu

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(
            title: "Claude Switch", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let profiles = viewModel.profiles
        let activeID = viewModel.activeProfileID

        if profiles.isEmpty {
            let none = NSMenuItem(
                title: "No accounts captured yet",
                action: nil, keyEquivalent: "")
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
                item.isEnabled = !viewModel.isBusy
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())

        let add = NSMenuItem(
            title: "Add account…", action: #selector(addClicked),
            keyEquivalent: "")
        add.target = self
        add.isEnabled = !viewModel.isBusy
        menu.addItem(add)

        let settings = NSMenuItem(
            title: "Settings…", action: #selector(openSettings),
            keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit Claude Switch",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        statusItem.menu = menu
    }

    private func makeProfileTitle(_ profile: Profile) -> NSAttributedString {
        var parts = [profile.emailAddress]
        if let plan = profile.planLabel, !plan.isEmpty { parts.append(plan) }
        if let quota = viewModel.quotaCache[profile.id] {
            parts.append("5h \(Self.percent(quota.fiveHourUtilization))")
            parts.append("7d \(Self.percent(quota.sevenDayUtilization))")
        }
        let attr = NSMutableAttributedString()
        attr.append(NSAttributedString(
            string: "\(profile.shownName)\n",
            attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.labelColor,
            ]))
        attr.append(NSAttributedString(
            string: parts.joined(separator: " · "),
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        return attr
    }

    private static func percent(_ v: Double) -> String {
        if v <= 0 { return "0%" }
        if v >= 10 { return "\(Int(v.rounded()))%" }
        return String(format: "%.1f%%", v)
    }

    // MARK: - Actions

    @objc private func profileClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              id != viewModel.activeProfileID else { return }
        viewModel.attemptSwitch(to: id)
    }

    @objc private func addClicked() {
        viewModel.addAccount()
    }

    @objc private func openSettings() {
        settingsWindow.showWindow()
    }
}
