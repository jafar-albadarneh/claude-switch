import Foundation

/// Pure decision function for the auto-switch feature: given the active
/// profile, a cache of recent quotas, and a depletion threshold, decide
/// whether to stay, switch to a specific other profile, or report that
/// no viable alternative exists.
///
/// Kept pure (no side effects, no I/O) so the policy is testable. The
/// caller (AutoSwitchController) handles fetching quotas, checking
/// running claude, calling the engine, and surfacing the result.
public enum AutoSwitchEvaluator {
    public enum Decision: Equatable {
        case stay
        case switchTo(profileID: String)
        case noViableTarget
    }

    public static func evaluate(
        activeProfileID: String,
        profiles: [Profile],
        quotas: [String: UsageQuota],
        thresholdPercent: Double
    ) -> Decision {
        guard let activeQuota = quotas[activeProfileID] else { return .stay }
        let activeWorst = max(
            activeQuota.fiveHourUtilization, activeQuota.sevenDayUtilization)
        if activeWorst < thresholdPercent { return .stay }

        // Active is at/past the threshold. Find the alternative with the
        // most headroom (lowest worst-of-5h-or-7d utilization) and require
        // that it is itself below the threshold.
        let alternatives: [(profile: Profile, worst: Double)] = profiles
            .filter { $0.id != activeProfileID }
            .compactMap { profile in
                guard let q = quotas[profile.id] else { return nil }
                let worst = max(q.fiveHourUtilization, q.sevenDayUtilization)
                guard worst < thresholdPercent else { return nil }
                return (profile, worst)
            }
            .sorted { $0.worst < $1.worst }

        guard let pick = alternatives.first else { return .noViableTarget }
        return .switchTo(profileID: pick.profile.id)
    }
}
