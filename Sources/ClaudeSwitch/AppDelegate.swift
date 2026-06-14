import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var env: AppEnvironment?
    private var statusController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = AppIcon.make()
        let env = AppEnvironment()
        self.env = env
        statusController = StatusBarController(env: env)

        // Self-heal shell integration: if the user has the hook installed,
        // re-point ~/.local/bin/claude-switch at this app's CLI. Survives the
        // app moving or an old brew cask being uninstalled, which would
        // otherwise dangle the symlink and silently stop bindings from firing.
        ShellIntegrationManager.repairCLISymlinkIfNeeded()
    }
}
