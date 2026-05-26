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

    /// Best-effort short label like "Max 20x", "Max", or "Pro".
    ///
    /// Real Max accounts have `seatTier: null` and `billingType: "stripe_subscription"`,
    /// which carries no plan information. The actual plan lives in
    /// `organizationRateLimitTier` (e.g. `default_claude_max_20x`, which gives us
    /// both the tier AND the variant) and `organizationType` (e.g. `claude_max`).
    /// We check in order of specificity so the most useful label wins.
    private static func derivePlanLabel(_ oauth: [String: Any]) -> String? {
        for key in [
            "organizationRateLimitTier",
            "organizationType",
            "seatTier",
            "billingType",
        ] {
            if let s = oauth[key] as? String, let label = prettyPlan(s) {
                return label
            }
        }
        return nil
    }

    /// Maps Claude's raw plan identifiers to short user-facing labels. We pattern
    /// match against the lowercased raw value so changes in casing or prefixing
    /// (e.g. `claude_max_20x` vs `default_claude_max_20x`) don't break us.
    private static func prettyPlan(_ raw: String) -> String? {
        let lower = raw.lowercased()
        // Most specific first so "max_20x" wins over plain "max".
        if lower.contains("max_20x") { return "Max 20x" }
        if lower.contains("max_5x")  { return "Max 5x" }
        if lower.contains("max")        { return "Max" }
        if lower.contains("pro")        { return "Pro" }
        if lower.contains("team")       { return "Team" }
        if lower.contains("enterprise") { return "Enterprise" }
        if lower.contains("free")       { return "Free" }
        if lower.contains("console")    { return "Console" }
        return nil
    }
}
