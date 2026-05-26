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
        """)
}

func resolveProfileRef(_ ref: String) throws -> Profile? {
    let profiles = try profileStore.allProfiles()
    if let byID = profiles.first(where: { $0.id == ref }) { return byID }
    return profiles.first(where: { $0.emailAddress.lowercased() == ref.lowercased() })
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
        // Binding-driven switching: the user's intent is explicit (they
        // bound the folder and just cd'd into it), so the running-Claude
        // guard does NOT apply here. In practice the user almost always
        // has a Claude process alive somewhere, and gating on that would
        // make the feature unfireable. The engine's own guard is bypassed
        // via force: true; the menu's manual-switch path keeps both.
        let engine = SwitchEngine(
            paths: paths, store: profileStore, keychain: keychain, account: account,
            isClaudeRunning: { false })
        let applier = BindingsApplier(
            bindingsStore: bindingsStore, profileStore: profileStore,
            switcher: { try engine.switchTo(profileID: $0, force: true) },
            isClaudeRunning: { false })
        let decision = try applier.apply(forPath: args[2])
        if case .switched(_, let email) = decision {
            // stdout, not stderr — the shell hook redirects stderr to
            // /dev/null. A one-liner on stdout shows up just above the
            // user's next prompt so they can see the switch happened.
            print("→ Claude Switch: switched to \(email)")
        }
        exit(0)

    case "bind":
        guard args.count >= 4 else {
            printToStderr(
                "usage: claude-switch bind <path> <email-or-profile-id> [--label LABEL]")
            exit(2)
        }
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
        print(CommandLine.arguments[0])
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
