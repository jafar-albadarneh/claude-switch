import AppKit
import ClaudeSwitchCore

/// Single place that wires up the real adapters (filesystem, Keychain CLI,
/// `claude` CLI) into the core engine. The status bar controller takes one of
/// these and never has to know about subprocess plumbing.
@MainActor
final class AppEnvironment {
    let paths: Paths
    let store: ProfileStore
    let keychain: SecurityCLIKeychain
    let claude: ClaudeCLI
    let engine: SwitchEngine
    let migrator: SetupMigrator
    let addAccount: AddAccountFlow
    let usage: UsageService
    let remoteUsage: RemoteUsageService
    let mcpConfig: McpConfigService
    let skillCatalog: SkillCatalogService
    let diagnostics: DiagnosticsService
    let account: String
    let diagnosticLog: DiagnosticLog

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths = Paths(home: home)
        let store = ProfileStore(paths: paths)
        let runner = SystemProcessRunner()
        let keychain = SecurityCLIKeychain(runner: runner)
        let diagnosticLog = DiagnosticLog(
            at: paths.switchRoot.appendingPathComponent("diagnostic.log"))
        let log: (String) -> Void = { diagnosticLog.log($0) }

        // v1 -> v2 layout migration: runs once on first 0.2.0 launch, then
        // schemaVersion is bumped and subsequent calls are no-ops. Swallow
        // errors: a failed migration logs and continues; the migrator's
        // rollback leaves the user with a usable v1 layout for next try.
        let layoutMigrator = LayoutMigrator(
            paths: paths, store: store, logger: log)
        do {
            _ = try layoutMigrator.migrateIfNeeded()
        } catch {
            log("LayoutMigrator failed: \(error). Will retry next launch.")
        }
        let claude = ClaudeCLI(
            runner: runner,
            claudeBinary: Self.findClaudeBinary(),
            scriptBinary: "/usr/bin/script",
            logger: log)
        let account = NSUserName()
        let engine = SwitchEngine(
            paths: paths,
            store: store,
            keychain: keychain,
            account: account,
            isClaudeRunning: { claude.isClaudeRunning() }
        )
        let migrator = SetupMigrator(
            paths: paths,
            store: store,
            keychain: keychain,
            account: account,
            oauthReader: ClaudeJSON.readOAuthAccount
        )
        let addAccount = AddAccountFlow(
            paths: paths,
            store: store,
            keychain: keychain,
            claude: claude,
            account: account,
            oauthReader: ClaudeJSON.readOAuthAccount,
            logger: log
        )

        self.paths = paths
        self.store = store
        self.keychain = keychain
        self.claude = claude
        self.engine = engine
        self.migrator = migrator
        self.addAccount = addAccount
        self.usage = UsageService(paths: paths)
        self.remoteUsage = RemoteUsageService(keychain: keychain, account: account)
        self.mcpConfig = McpConfigService(
            paths: paths,
            store: store,
            bindingsStore: BindingsStore(paths: paths),
            isClaudeRunning: { claude.isClaudeRunning() },
            logger: log)
        self.skillCatalog = SkillCatalogService(
            paths: paths, store: store, logger: log)
        self.diagnostics = DiagnosticsService(
            paths: paths,
            store: store,
            bindingsStore: BindingsStore(paths: paths),
            keychain: keychain,
            account: account,
            skillCatalog: SkillCatalogService(paths: paths, store: store, logger: log))
        self.account = account
        self.diagnosticLog = diagnosticLog
    }

    /// GUI apps launched from Finder have a stripped PATH, so resolve `claude`
    /// through the user's real login shell and a set of well-known install
    /// locations (see `ClaudeBinaryResolver`). Falls back to a bare name only
    /// when nothing resolves; the subprocess then fails with a message that the
    /// improved error surfacing reports clearly.
    private static func findClaudeBinary() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let resolved = ClaudeBinaryResolver.resolve(
            home: home,
            shellProbe: { probeLoginShellForClaude() },
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
        return resolved ?? "claude"
    }

    /// Run `command -v claude` under the user's actual login shell so PATH
    /// additions from their shell config (commonly `~/.local/bin` exported in
    /// `.zshrc`) are honored. Uses `$SHELL`, falling back to `/bin/zsh` (the
    /// macOS default) then `/bin/bash`.
    private static func probeLoginShellForClaude() -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"]
            ?? "/bin/zsh"
        for candidate in [shell, "/bin/zsh", "/bin/bash"] {
            guard FileManager.default.isExecutableFile(atPath: candidate) else { continue }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: candidate)
            // -l: source login files; -i: source interactive files (.zshrc),
            // where the native installer typically appends its PATH export.
            process.arguments = ["-lic", "command -v claude"]
            let out = Pipe()
            process.standardOutput = out
            process.standardError = Pipe()
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0,
                   let data = try? out.fileHandleForReading.readToEnd(),
                   let s = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !s.isEmpty {
                    return s
                }
            } catch {}
        }
        return nil
    }
}
