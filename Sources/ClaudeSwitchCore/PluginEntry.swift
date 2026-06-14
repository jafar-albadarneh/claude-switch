import Foundation

/// An installed plugin as shown in a Skills-tab group header. `id` is exactly
/// the `enabledPlugins` key Claude Code uses (`"name@marketplace"`), so the
/// master toggle writes straight through.
public struct PluginEntry: Equatable, Identifiable {
    public var id: String
    public var name: String
    public var marketplace: String
    public var version: String?
    public var isEnabled: Bool
    /// Absolute path to the plugin's installed code, already rebased onto the
    /// *target profile's* `config/.claude` tree (the raw `installPath` in
    /// `installed_plugins.json` points through the `~/.claude` symlink at the
    /// active profile, which is wrong for an inactive one).
    public var installPath: String?
    /// Skill directory names discovered under `<installPath>/skills/`.
    public var skillNames: [String]
    /// What else the plugin ships besides skills (so a no-skill plugin reads as
    /// "MCP server" rather than "0 of 0 skills").
    public var providesMcp: Bool
    public var providesCommands: Bool
    public var providesAgents: Bool
    public var providesHooks: Bool

    public init(
        id: String,
        name: String,
        marketplace: String,
        version: String? = nil,
        isEnabled: Bool,
        installPath: String? = nil,
        skillNames: [String] = [],
        providesMcp: Bool = false,
        providesCommands: Bool = false,
        providesAgents: Bool = false,
        providesHooks: Bool = false
    ) {
        self.id = id
        self.name = name
        self.marketplace = marketplace
        self.version = version
        self.isEnabled = isEnabled
        self.installPath = installPath
        self.skillNames = skillNames
        self.providesMcp = providesMcp
        self.providesCommands = providesCommands
        self.providesAgents = providesAgents
        self.providesHooks = providesHooks
    }

    /// One-line summary of what the plugin contributes, for the group caption.
    /// Falls back to "Plugin" when nothing is detectable.
    public var contributionSummary: String {
        var parts: [String] = []
        let n = skillNames.count
        if n > 0 { parts.append("\(n) skill\(n == 1 ? "" : "s")") }
        if providesMcp { parts.append("MCP server") }
        if providesCommands { parts.append("commands") }
        if providesAgents { parts.append("agents") }
        if providesHooks { parts.append("hooks") }
        return parts.isEmpty ? "Plugin" : parts.joined(separator: " \u{00B7} ")
    }

    /// Splits a `"name@marketplace"` key into its parts. A key without `@`
    /// (shouldn't happen) treats the whole string as the name.
    public static func splitID(_ id: String) -> (name: String, marketplace: String) {
        guard let at = id.lastIndex(of: "@") else { return (id, "") }
        return (String(id[id.startIndex..<at]), String(id[id.index(after: at)...]))
    }
}
