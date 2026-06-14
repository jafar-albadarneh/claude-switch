import Foundation

public enum DiagnosticSeverity: String, Equatable, Sendable {
    case ok       // healthy
    case warning  // works, but something's off / risky
    case failure  // broken; bindings or switching won't work right
}

/// A repair the UI can apply for a failing/warning check. Pure data — the GUI
/// layer interprets and executes it (some fixes touch the app bundle path or the
/// shell, which Core can't reach).
public enum DiagnosticFix: Equatable, Sendable {
    case repairCLISymlink
    case addLocalBinToPath
    case removeBindings(prefixes: [String])
    case cleanPlugins(profileID: String, ids: [String])
}

/// One row in the Diagnostics tab.
public struct DiagnosticItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String
    public var severity: DiagnosticSeverity
    public var fix: DiagnosticFix?
    /// Set for per-account checks so the UI can group them.
    public var profileID: String?

    public init(
        id: String, title: String, detail: String,
        severity: DiagnosticSeverity, fix: DiagnosticFix? = nil, profileID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.severity = severity
        self.fix = fix
        self.profileID = profileID
    }
}

/// Runs claude-switch's own health checks: the things that silently break
/// bindings and switching but that Claude Code's `/doctor` never looks at — a
/// dangling CLI symlink, a `~/.claude` that isn't the expected symlink, missing
/// Keychain tokens, stale bindings, and plugins whose cache vanished.
///
/// Environment-dependent checks that need the GUI (is `~/.local/bin` on the
/// login PATH, is the `claude` binary resolvable) are added by the view model;
/// this service covers everything reachable from the filesystem + Keychain so it
/// stays unit-testable.
public final class DiagnosticsService {
    private let paths: Paths
    private let store: ProfileStore
    private let bindingsStore: BindingsStore
    private let keychain: KeychainStore
    private let account: String
    private let skillCatalog: SkillCatalogService
    private let router: ClaudeConfigRouter
    private let fileManager: FileManager

    public init(
        paths: Paths,
        store: ProfileStore,
        bindingsStore: BindingsStore,
        keychain: KeychainStore,
        account: String,
        skillCatalog: SkillCatalogService,
        fileManager: FileManager = .default
    ) {
        self.paths = paths
        self.store = store
        self.bindingsStore = bindingsStore
        self.keychain = keychain
        self.account = account
        self.skillCatalog = skillCatalog
        self.router = ClaudeConfigRouter(paths: paths, store: store, fileManager: fileManager)
        self.fileManager = fileManager
    }

    public func run() -> [DiagnosticItem] {
        var items: [DiagnosticItem] = []
        items.append(contentsOf: shellIntegrationChecks())
        items.append(contentsOf: activeProfileChecks())
        items.append(contentsOf: bindingChecks())
        items.append(contentsOf: perProfileChecks())
        return items
    }

    // MARK: - Shell integration

    private func shellIntegrationChecks() -> [DiagnosticItem] {
        guard hookMarkerPresent() else {
            return [DiagnosticItem(
                id: "shell.hook",
                title: "Shell integration",
                detail: "Not installed. Bindings won't switch accounts on cd. Enable it in General.",
                severity: .warning)]
        }
        // Hook is installed → the symlink it relies on must resolve.
        if CLISymlink.resolvesToValidExecutable(home: paths.home, fileManager: fileManager) {
            return [DiagnosticItem(
                id: "shell.symlink",
                title: "Shell CLI link",
                detail: "~/.local/bin/claude-switch resolves to a working CLI.",
                severity: .ok)]
        }
        return [DiagnosticItem(
            id: "shell.symlink",
            title: "Shell CLI link",
            detail: "~/.local/bin/claude-switch is missing or points at a deleted app, so the cd hook silently does nothing. Repair it.",
            severity: .failure,
            fix: .repairCLISymlink)]
    }

    private func hookMarkerPresent() -> Bool {
        for name in [".zshrc", ".bashrc", ".bash_profile"] {
            if ShellHookInstaller.isInstalled(rcFile: paths.home.appendingPathComponent(name)) {
                return true
            }
        }
        return false
    }

    // MARK: - Active profile

    private func activeProfileChecks() -> [DiagnosticItem] {
        var items: [DiagnosticItem] = []
        let activeID = (try? store.activeProfileID()) ?? nil

        // Orphaned active pointer: state says a profile is active but its dir is gone.
        if let activeID, !fileManager.fileExists(atPath: paths.profileDir(activeID).path) {
            items.append(DiagnosticItem(
                id: "active.orphaned",
                title: "Active account pointer",
                detail: "State points at a profile (\(activeID)) whose folder no longer exists. Switch to a valid account.",
                severity: .failure))
            return items
        }

        // ~/.claude should be a symlink into the active profile's config/.claude.
        guard activeID != nil else { return items }
        let live = paths.liveClaudeDir.path
        var isDir: ObjCBool = false
        let exists = fileManager.fileExists(atPath: live, isDirectory: &isDir)
        if let dest = try? fileManager.destinationOfSymbolicLink(atPath: live) {
            let expected = paths.profileDotClaude(activeID!).path
            let resolved = dest.hasPrefix("/") ? dest
                : paths.liveClaudeDir.deletingLastPathComponent().appendingPathComponent(dest).path
            if URL(fileURLWithPath: resolved).resolvingSymlinksInPath().path
                == URL(fileURLWithPath: expected).resolvingSymlinksInPath().path {
                items.append(DiagnosticItem(
                    id: "active.symlink", title: "~/.claude link",
                    detail: "Points at the active account's config.", severity: .ok))
            } else {
                items.append(DiagnosticItem(
                    id: "active.symlink", title: "~/.claude link",
                    detail: "~/.claude points somewhere other than the active account. Switch accounts to re-point it.",
                    severity: .warning))
            }
        } else if exists && isDir.boolValue {
            items.append(DiagnosticItem(
                id: "active.symlink", title: "~/.claude link",
                detail: "~/.claude is a real folder, not a managed symlink. Adopt or switch an account to bring it under management.",
                severity: .warning))
        }
        return items
    }

    // MARK: - Bindings

    private func bindingChecks() -> [DiagnosticItem] {
        let bindings = (try? bindingsStore.load()) ?? []
        guard !bindings.isEmpty else { return [] }
        let profileIDs = Set(((try? store.allProfiles()) ?? []).map(\.id))
        var stale: [(prefix: String, why: String)] = []
        for b in bindings {
            if !profileIDs.contains(b.profileID) {
                stale.append((b.prefix, "its account was removed"))
            } else {
                var isDir: ObjCBool = false
                if !(fileManager.fileExists(atPath: b.prefix, isDirectory: &isDir) && isDir.boolValue) {
                    stale.append((b.prefix, "the folder no longer exists"))
                }
            }
        }
        guard !stale.isEmpty else {
            return [DiagnosticItem(
                id: "bindings", title: "Repo bindings",
                detail: "\(bindings.count) binding\(bindings.count == 1 ? "" : "s"), all valid.",
                severity: .ok)]
        }
        let detail = stale.map { "\(homeShorten($0.prefix)) — \($0.why)" }.joined(separator: "\n")
        return [DiagnosticItem(
            id: "bindings.stale", title: "Stale bindings",
            detail: "\(stale.count) binding\(stale.count == 1 ? "" : "s") point nowhere:\n\(detail)",
            severity: .failure,
            fix: .removeBindings(prefixes: stale.map(\.prefix)))]
    }

    // MARK: - Per profile

    private func perProfileChecks() -> [DiagnosticItem] {
        var items: [DiagnosticItem] = []
        let activeID = (try? store.activeProfileID()) ?? nil
        for profile in (try? store.allProfiles()) ?? [] {
            // Keychain backup token: without it, switching to this account fails.
            let hasToken = (try? keychain.read(
                service: profile.keychainBackupService, account: account)) ?? nil != nil
            if !hasToken && profile.id != activeID {
                items.append(DiagnosticItem(
                    id: "token.\(profile.id)", title: "Keychain token",
                    detail: "No saved token for \(profile.shownName). Switching to it will fail until you sign in again.",
                    severity: .warning, profileID: profile.id))
            }

            // Plugins enabled/installed but whose cache dir is gone (the
            // "plugin directory does not exist" hook error).
            let dangling = danglingPlugins(profileID: profile.id)
            if !dangling.isEmpty {
                items.append(DiagnosticItem(
                    id: "plugins.\(profile.id)", title: "Broken plugins",
                    detail: "\(profile.shownName): \(dangling.joined(separator: ", ")) " +
                        "\(dangling.count == 1 ? "is" : "are") enabled but \(dangling.count == 1 ? "its" : "their") files are missing. Clean up the references.",
                    severity: .failure,
                    fix: .cleanPlugins(profileID: profile.id, ids: dangling),
                    profileID: profile.id))
            }
        }
        return items
    }

    /// Plugin ids that are enabled for a profile but whose install path is gone.
    private func danglingPlugins(profileID: String) -> [String] {
        let settingsURL = (try? router.settingsJSONURL(profileID: profileID))
        let enabled = settingsURL
            .flatMap { (try? JSONFileEditor.readObject(at: $0, fileManager: fileManager)) ?? nil }?["enabledPlugins"] as? [String: Any] ?? [:]
        let enabledIDs = Set(enabled.compactMap { (k, v) in (v as? Bool) == true ? k : nil })
        guard !enabledIDs.isEmpty else { return [] }

        let plugins = (try? skillCatalog.plugins(profileID: profileID)) ?? []
        let byID = Dictionary(uniqueKeysWithValues: plugins.map { ($0.id, $0) })

        var dangling: [String] = []
        for id in enabledIDs {
            guard let plugin = byID[id] else {
                dangling.append(id)  // enabled but not in installed_plugins.json
                continue
            }
            if let path = plugin.installPath, !fileManager.fileExists(atPath: path) {
                dangling.append(id)  // installed record exists but cache dir is gone
            }
        }
        return dangling.sorted()
    }

    private func homeShorten(_ path: String) -> String {
        let home = paths.home.path
        return path.hasPrefix(home + "/") || path == home
            ? "~" + String(path.dropFirst(home.count))
            : path
    }
}
