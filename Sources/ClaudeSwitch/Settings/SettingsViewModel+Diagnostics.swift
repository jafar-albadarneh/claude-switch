import AppKit
import ClaudeSwitchCore

extension SettingsViewModel {

    /// Run all checks: the Core filesystem/profile/binding/plugin checks plus the
    /// environment checks that need the GUI (login PATH, `claude` resolvable).
    func runDiagnostics() async {
        if diagnostics.isEmpty { diagnosticsLoadState = .loading }
        let service = env.diagnostics
        let home = env.paths.home.path
        let hookInstalled = ShellIntegrationManager.markerPresent()

        let items: [DiagnosticItem] = await Task.detached {
            var core = service.run()
            core.append(contentsOf: Self.environmentChecks(home: home, hookInstalled: hookInstalled))
            return core
        }.value

        diagnostics = Self.sortBySeverity(items)
        diagnosticsLoadState = .loaded
        onChange?()  // refresh the sidebar badge
    }

    /// Checks that depend on the user's real shell/PATH, which the sandboxed GUI
    /// process can't read from its own environment.
    nonisolated private static func environmentChecks(home: String, hookInstalled: Bool) -> [DiagnosticItem] {
        var items: [DiagnosticItem] = []

        // `claude` resolvable (needed for Add Account).
        let claudePath = ClaudeBinaryResolver.resolve(
            home: home,
            shellProbe: { loginShellOutput("command -v claude") },
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
        if claudePath != nil {
            items.append(DiagnosticItem(
                id: "env.claude", title: "claude CLI",
                detail: "Found at \(claudePath!).", severity: .ok))
        } else {
            items.append(DiagnosticItem(
                id: "env.claude", title: "claude CLI",
                detail: "Couldn't find the claude binary on your login PATH. Add Account and switching need it. Install Claude Code or add it to PATH.",
                severity: .warning))
        }

        // ~/.local/bin on PATH — only matters when the shell hook is installed.
        if hookInstalled {
            let path = loginShellOutput("echo $PATH") ?? ""
            let binDir = home + "/.local/bin"
            if path.split(separator: ":").contains(where: { $0 == Substring(binDir) }) {
                items.append(DiagnosticItem(
                    id: "env.path", title: "~/.local/bin on PATH",
                    detail: "On your PATH, so the cd hook can find claude-switch.", severity: .ok))
            } else {
                items.append(DiagnosticItem(
                    id: "env.path", title: "~/.local/bin on PATH",
                    detail: "Not on your login PATH, so the cd hook can't run claude-switch. Add it to fix bindings.",
                    severity: .failure, fix: .addLocalBinToPath))
            }
        }
        return items
    }

    /// Run a command under the user's login shell and return trimmed stdout.
    nonisolated private static func loginShellOutput(_ command: String) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        for candidate in [shell, "/bin/zsh", "/bin/bash"] {
            guard FileManager.default.isExecutableFile(atPath: candidate) else { continue }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: candidate)
            p.arguments = ["-lic", command]
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
            do {
                try p.run(); p.waitUntilExit()
                if p.terminationStatus == 0,
                   let data = try? out.fileHandleForReading.readToEnd(),
                   let s = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    return s
                }
            } catch {}
        }
        return nil
    }

    private static func sortBySeverity(_ items: [DiagnosticItem]) -> [DiagnosticItem] {
        func rank(_ s: DiagnosticSeverity) -> Int { s == .failure ? 0 : (s == .warning ? 1 : 2) }
        return items.enumerated().sorted {
            rank($0.element.severity) != rank($1.element.severity)
                ? rank($0.element.severity) < rank($1.element.severity)
                : $0.offset < $1.offset
        }.map(\.element)
    }

    // MARK: - Fixes

    func applyDiagnosticFix(_ item: DiagnosticItem) {
        guard let fix = item.fix else { return }
        switch fix {
        case .repairCLISymlink:
            ShellIntegrationManager.repairCLISymlinkIfNeeded()
        case .addLocalBinToPath:
            addLocalBinToPath()
        case .removeBindings(let prefixes):
            for prefix in prefixes { removeBinding(prefix: prefix) }
        case .cleanPlugins(let profileID, let ids):
            for id in ids {
                try? env.skillCatalog.uninstallPlugin(id: id, profileID: profileID)
            }
        }
        Task { await runDiagnostics() }
    }

    /// Insert `export PATH="$HOME/.local/bin:$PATH"` just above the Claude Switch
    /// marker block in the user's zshrc, so it runs before the cd hook.
    private func addLocalBinToPath() {
        let rc = env.paths.home.appendingPathComponent(".zshrc")
        guard var contents = try? String(contentsOf: rc, encoding: .utf8) else { return }
        let exportLine = "export PATH=\"$HOME/.local/bin:$PATH\""
        if contents.contains(exportLine) { return }
        let marker = ShellHookInstaller.beginMarker
        if let range = contents.range(of: marker) {
            contents.replaceSubrange(range, with: "\(exportLine)\n\n\(marker)")
        } else {
            contents += "\n\(exportLine)\n"
        }
        try? contents.write(to: rc, atomically: true, encoding: .utf8)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Added ~/.local/bin to your PATH"
        alert.informativeText = "Open a new terminal (or run `source ~/.zshrc`) for bindings to start firing."
        alert.runModal()
    }
}
