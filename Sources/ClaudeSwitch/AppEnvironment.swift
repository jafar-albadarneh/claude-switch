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
        self.account = account
        self.diagnosticLog = diagnosticLog
    }

    /// GUI apps launched from Finder have a stripped PATH, so resolve `claude`
    /// through the user's login shell. Falls back to a bare name (subprocess
    /// will then fail with a clearer error than we can craft here).
    private static func findClaudeBinary() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-lc", "command -v claude"]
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
        return "claude"
    }
}
