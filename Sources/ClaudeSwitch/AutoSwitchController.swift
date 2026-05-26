import AppKit
import ClaudeSwitchCore

/// Periodically polls `/api/oauth/usage` for every profile, asks
/// `AutoSwitchEvaluator` whether to switch, and performs the switch when the
/// active account crosses the depletion threshold. The decision logic itself
/// lives in `AutoSwitchEvaluator` (pure, fully tested). This controller is the
/// I/O glue: Timer ticks, Keychain reads, HTTP fetches, engine calls.
@MainActor
final class AutoSwitchController {
    private let env: AppEnvironment
    private var timer: Timer?

    /// How often to refresh quotas + re-evaluate. Anthropic's rate-limit window
    /// is 5 hours, so 5 minutes gives us 60× oversample without hammering.
    private let pollInterval: TimeInterval = 5 * 60

    /// Trigger an auto-switch when the worst-of-5h-or-7d utilization is at or
    /// above this percentage.
    private let thresholdPercent: Double = 95.0

    /// Set by `StatusBarController` to surface the switch in the UI.
    var onSwitched: ((Profile) -> Void)?

    init(env: AppEnvironment) {
        self.env = env
    }

    var isEnabled: Bool {
        (try? env.store.autoSwitchEnabled()) ?? false
    }

    func setEnabled(_ enabled: Bool) throws {
        try env.store.setAutoSwitchEnabled(enabled)
        if enabled { start() } else { stop() }
    }

    /// Starts the polling timer if the toggle is on. Idempotent.
    func start() {
        stop()
        guard isEnabled else { return }
        let t = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) {
            [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in await self.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // One immediate tick so the first evaluation doesn't wait 5 minutes.
        Task { @MainActor in await tick() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Single evaluation pass. Public so a future "Check now" menu item could
    /// trigger it manually. Safe to call concurrently with itself; the worst
    /// case is two switches in flight, and the engine's running-claude guard
    /// would refuse the second.
    func tick() async {
        guard isEnabled else { return }
        guard let activeID = (try? env.store.activeProfileID()) ?? nil else { return }
        let profiles = (try? env.store.allProfiles()) ?? []
        guard profiles.count >= 2 else { return }

        // Refresh quota for each profile via its saved backup token.
        var quotas: [String: UsageQuota] = [:]
        for profile in profiles {
            if let quota = try? await env.remoteUsage.quota(
                forKeychainService: profile.keychainBackupService) {
                quotas[profile.id] = quota
            }
        }

        let decision = AutoSwitchEvaluator.evaluate(
            activeProfileID: activeID,
            profiles: profiles,
            quotas: quotas,
            thresholdPercent: thresholdPercent)

        switch decision {
        case .stay, .noViableTarget:
            return
        case .switchTo(let targetID):
            guard let target = profiles.first(where: { $0.id == targetID })
            else { return }
            do {
                try env.engine.switchTo(profileID: targetID, force: false)
                onSwitched?(target)
            } catch SwitchError.claudeRunning {
                // Don't auto-force during a live session.
                return
            } catch {
                // Other failures are silent here; DiagnosticLog has the trail.
                return
            }
        }
    }
}
