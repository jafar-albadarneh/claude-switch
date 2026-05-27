import Foundation
import ClaudeSwitchCore

// MARK: - Setup

let home = FileManager.default.homeDirectoryForCurrentUser
let paths = Paths(home: home)
let bindingsStore = BindingsStore(paths: paths)
let profileStore = ProfileStore(paths: paths)
let runner = SystemProcessRunner()
let keychain = SecurityCLIKeychain(runner: runner)
let claudeBinaryPath = ProcessInfo.processInfo.environment["CLAUDE_SWITCH_CLAUDE_BIN"]
    ?? "claude"
let claudeCLI = ClaudeCLI(
    runner: runner, claudeBinary: claudeBinaryPath, scriptBinary: "/usr/bin/script")
let account = NSUserName()

/// Run the v1 -> v2 layout migration lazily. After the first successful run
/// the schemaVersion is set and subsequent calls are cheap no-ops, so it's
/// safe to invoke at the top of every CLI command.
func runLayoutMigrationIfNeeded() {
    let migrator = LayoutMigrator(paths: paths, store: profileStore)
    _ = try? migrator.migrateIfNeeded()
}

// MARK: - Helpers

func printToStderr(_ s: String) {
    FileHandle.standardError.write(Data((s + "\n").utf8))
}

func printUsage() {
    printToStderr("""
        claude-switch — per-repo Claude account binding

        Usage:
          claude-switch ensure-for <path>
          claude-switch bind <path> <email-or-profile-id> [--label LABEL]
          claude-switch unbind <path>
          claude-switch list
          claude-switch install [--shell zsh|bash]
          claude-switch uninstall
          claude-switch which
          claude-switch prompt-fragment
        """)
}

func resolveProfileRef(_ ref: String) throws -> Profile? {
    let profiles = try profileStore.allProfiles()
    if let byID = profiles.first(where: { $0.id == ref }) { return byID }
    return profiles.first(where: { $0.emailAddress.lowercased() == ref.lowercased() })
}

/// Reads CLAUDE_CONFIG_DIR from the env if set, then walks the saved profiles
/// to find one whose `profileConfigDir` resolves to that exact path. Returns
/// nil when no env var is set, or when the value doesn't match any profile
/// (e.g. user pointed it somewhere themselves).
func profileMatchingActiveConfigDir() -> Profile? {
    guard let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"],
          !dir.isEmpty else { return nil }
    let resolved = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path
    let profiles = (try? profileStore.allProfiles()) ?? []
    return profiles.first {
        paths.profileConfigDir($0.id).resolvingSymlinksInPath().path == resolved
    }
}

// MARK: - Dispatch

let args = CommandLine.arguments
guard args.count >= 2 else { printUsage(); exit(2) }

do {
    switch args[1] {
    case "ensure-for":
        guard args.count >= 3 else {
            printToStderr("usage: claude-switch ensure-for <path>"); exit(2)
        }
        runLayoutMigrationIfNeeded()
        let applier = BindingsApplier(
            bindingsStore: bindingsStore,
            profileStore: profileStore,
            paths: paths,
            keychain: keychain,
            account: account)
        let decision = try applier.apply(forPath: args[2])
        // Stdout is shell code; the user's shell hook does
        //   eval "$(claude-switch ensure-for "$PWD" 2>/dev/null)"
        // so anything we print here lands directly in the env.
        FileHandle.standardOutput.write(Data(applier.snippet(for: decision).utf8))
        exit(0)

    case "bind":
        guard args.count >= 4 else {
            printToStderr(
                "usage: claude-switch bind <path> <email-or-profile-id> [--label LABEL]")
            exit(2)
        }
        runLayoutMigrationIfNeeded()
        let path = args[2]
        let ref = args[3]
        var label: String?
        if args.count >= 6, args[4] == "--label" { label = args[5] }
        guard let profile = try resolveProfileRef(ref) else {
            printToStderr("No profile matching '\(ref)'. Available:")
            for p in try profileStore.allProfiles() {
                printToStderr("  \(p.emailAddress)  (id \(p.id))")
            }
            exit(1)
        }
        try bindingsStore.add(Binding(
            prefix: path, profileID: profile.id, label: label))
        print("Bound \(Binding.normalize(path)) → \(profile.emailAddress)")
        exit(0)

    case "unbind":
        guard args.count >= 3 else {
            printToStderr("usage: claude-switch unbind <path>"); exit(2)
        }
        try bindingsStore.remove(prefix: args[2])
        print("Unbound \(Binding.normalize(args[2]))")
        exit(0)

    case "list":
        let bindings = try bindingsStore.load()
        if bindings.isEmpty { print("No bindings."); exit(0) }
        let profiles = try profileStore.allProfiles()
        let byID = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        for b in bindings {
            let who = byID[b.profileID]?.emailAddress ?? "(profile removed)"
            let label = b.label.map { "  [\($0)]" } ?? ""
            print("\(b.prefix)\n  → \(who)\(label)")
        }
        exit(0)

    case "install":
        var explicitShell: ShellHookInstaller.Shell?
        var i = 2
        while i < args.count {
            if args[i] == "--shell", i + 1 < args.count,
               let s = ShellHookInstaller.Shell(rawValue: args[i + 1]) {
                explicitShell = s
                i += 2
            } else {
                i += 1
            }
        }
        let detected = explicitShell ?? ShellHookInstaller.detect(
            from: ProcessInfo.processInfo.environment["SHELL"])
        guard let shell = detected else {
            printToStderr(
                "Could not auto-detect shell from $SHELL. Pass --shell zsh or --shell bash.")
            exit(1)
        }
        let rc = home.appendingPathComponent(shell == .zsh ? ".zshrc" : ".bashrc")
        try ShellHookInstaller.install(shell, rcFile: rc)
        print("Installed Claude Switch hook into \(rc.path).")

        // Symlink ~/.local/bin/claude-switch -> the running binary so the
        // shell hook can find us. If the .app moves, re-run install.
        let binDir = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(
            at: binDir, withIntermediateDirectories: true)
        let symlink = binDir.appendingPathComponent("claude-switch")
        let runningBinary = URL(fileURLWithPath:
            Bundle.main.executablePath ?? CommandLine.arguments[0])
            .resolvingSymlinksInPath()
        try? FileManager.default.removeItem(at: symlink)
        try FileManager.default.createSymbolicLink(
            at: symlink, withDestinationURL: runningBinary)
        print("Linked \(symlink.path) → \(runningBinary.path).")

        let pathParts = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .components(separatedBy: ":")
        if !pathParts.contains(binDir.path) {
            printToStderr("""

                Note: \(binDir.path) is not currently on your $PATH.
                Add this above the Claude Switch marker block in \(rc.path):
                  export PATH="$HOME/.local/bin:$PATH"
                """)
        }
        print("Reopen your terminals or `source \(rc.path)` to activate.")
        exit(0)

    case "uninstall":
        var removed = false
        for name in [".zshrc", ".bashrc", ".bash_profile"] {
            let rc = home.appendingPathComponent(name)
            if ShellHookInstaller.isInstalled(rcFile: rc) {
                try ShellHookInstaller.uninstall(rcFile: rc)
                print("Removed Claude Switch hook from \(rc.path).")
                removed = true
            }
        }
        let symlink = home.appendingPathComponent(".local/bin/claude-switch")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: symlink.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            try? FileManager.default.removeItem(at: symlink)
            print("Removed \(symlink.path).")
            removed = true
        }
        if !removed { print("No Claude Switch shell integration found.") }
        exit(0)

    case "which":
        // The binary itself.
        print(CommandLine.arguments[0])

        // What account is THIS shell on?
        let envDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]
        if let envDir, !envDir.isEmpty {
            if let p = profileMatchingActiveConfigDir() {
                print("This shell: \(p.emailAddress)  (binding-scoped)")
            } else {
                print("This shell: CLAUDE_CONFIG_DIR=\(envDir)  (not a managed profile)")
            }
        } else {
            print("This shell: no binding active; using the global active account.")
        }

        // The global active (set by the menu bar / Accounts tab).
        if let activeID = try? profileStore.activeProfileID(),
           let active = try? profileStore.load(id: activeID) {
            print("Global active: \(active.emailAddress)")
        } else {
            print("Global active: (none)")
        }
        exit(0)

    case "prompt-fragment":
        // Emits a tiny shell-safe string the user can drop into their prompt
        // to see which account this shell is on at a glance. Empty output
        // when no binding is active so unbound shells don't show clutter.
        if let p = profileMatchingActiveConfigDir() {
            let display = p.customName?.isEmpty == false
                ? p.customName!
                : p.displayName ?? p.emailAddress
            print("[\(display)]")
        }
        exit(0)

    case "--help", "-h", "help":
        printUsage()
        exit(0)

    default:
        printToStderr("Unknown subcommand: \(args[1])")
        printUsage()
        exit(2)
    }
} catch {
    printToStderr("Error: \(error)")
    exit(1)
}
