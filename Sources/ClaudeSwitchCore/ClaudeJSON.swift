import Foundation

/// Lightweight parser for the parts of `~/.claude.json` we care about. We do not
/// model the whole file because it changes between Claude Code releases; we only
/// peek at the `oauthAccount` block to extract identity for a new profile.
public enum ClaudeJSON {
    public static func readOAuthAccount(from url: URL) throws -> OAuthAccountInfo? {
        let data = try Data(contentsOf: url)
        let top = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let oauth = top?["oauthAccount"] as? [String: Any],
              let email = oauth["emailAddress"] as? String else { return nil }
        return OAuthAccountInfo(
            emailAddress: email,
            displayName: oauth["displayName"] as? String,
            organizationName: oauth["organizationName"] as? String,
            accountUuid: oauth["accountUuid"] as? String,
            planLabel: derivePlanLabel(oauth)
        )
    }

    /// Best-effort short label like "Max" or "Pro". Falls back through seatTier,
    /// then billingType. Returns nil when neither carries plan information.
    private static func derivePlanLabel(_ oauth: [String: Any]) -> String? {
        for key in ["seatTier", "billingType"] {
            if let s = oauth[key] as? String, let label = prettyPlan(s) {
                return label
            }
        }
        return nil
    }

    private static func prettyPlan(_ raw: String) -> String? {
        let lower = raw.lowercased()
        if lower.contains("max") { return "Max" }
        if lower.contains("pro") { return "Pro" }
        if lower.contains("team") { return "Team" }
        if lower.contains("enterprise") { return "Enterprise" }
        if lower.contains("free") { return "Free" }
        if lower.contains("console") { return "Console" }
        return nil
    }
}
