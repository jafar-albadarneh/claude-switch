import Foundation
@testable import ClaudeSwitchCore

/// Seeds a profile on disk + in the keychain so engine tests can simulate an
/// already-captured account: profile.json, a dot-claude dir with a marker file
/// (to prove directory isolation), a saved claude.json, and a backup token.
@discardableResult
func seedProfile(
    store: ProfileStore,
    paths: Paths,
    keychain: KeychainStore,
    account: String,
    id: String,
    email: String = "user@example.com",
    claudeJSON: String,
    token: String,
    marker: String = "data",
    createdAt: Date = Date()
) throws -> Profile {
    let profile = Profile(id: id, emailAddress: email, createdAt: createdAt)
    try store.save(profile)
    let dot = paths.profileDotClaude(id)
    try FileManager.default.createDirectory(at: dot, withIntermediateDirectories: true)
    try Data(marker.utf8).write(to: dot.appendingPathComponent("marker.txt"))
    try Data(claudeJSON.utf8).write(to: paths.profileClaudeJSON(id))
    try keychain.write(Data(token.utf8), service: profile.keychainBackupService, account: account)
    return profile
}

/// Lighter-weight seed for MCP/Skill service tests: just a profile.json and a
/// `.claude.json` snapshot (no keychain, no marker). Returns the profile id.
@discardableResult
func seedProfileConfig(
    store: ProfileStore,
    paths: Paths,
    id: String,
    claudeJSON: String = "{}",
    createdAt: Date = Date()
) throws -> Profile {
    let profile = Profile(id: id, emailAddress: "\(id)@example.com", createdAt: createdAt)
    try store.save(profile)
    try FileManager.default.createDirectory(
        at: paths.profileDotClaude(id), withIntermediateDirectories: true)
    try Data(claudeJSON.utf8).write(to: paths.profileClaudeJSON(id))
    return profile
}

/// Writes a `settings.json` into the profile's `.claude` tree.
func seedSettingsJSON(paths: Paths, id: String, json: String) throws {
    try FileManager.default.createDirectory(
        at: paths.profileDotClaude(id), withIntermediateDirectories: true)
    try Data(json.utf8).write(to: paths.profileSettingsJSON(id))
}

/// Writes a personal skill `SKILL.md` into the profile's `.claude/skills/<name>/`.
func seedSkill(paths: Paths, id: String, name: String, frontmatter: String) throws {
    let dir = paths.profileSkillsDir(id).appendingPathComponent(name)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(frontmatter.utf8).write(to: dir.appendingPathComponent("SKILL.md"))
}

/// Writes an `installed_plugins.json` and a fake plugin cache (with optional
/// skills) into the profile's `.claude/plugins/` tree. `installPath` in the
/// file is recorded relative to a real `~/.claude` home so the rebasing logic
/// has something to rewrite. Returns the cache dir for the plugin.
@discardableResult
func seedPluginCache(
    paths: Paths,
    id: String,
    pluginID: String,
    version: String,
    skillNames: [String] = []
) throws -> URL {
    let (name, marketplace) = PluginEntry.splitID(pluginID)
    // The cache path as Claude records it: under the *live* ~/.claude tree.
    let liveCacheRel = ".claude/plugins/cache/\(marketplace)/\(name)/\(version)"
    let recordedInstallPath = paths.home.appendingPathComponent(liveCacheRel).path

    // Physically create the plugin under the *profile's* config/.claude so the
    // rebased path resolves to real files.
    let profileCache = paths.profileDotClaude(id)
        .appendingPathComponent("plugins/cache/\(marketplace)/\(name)/\(version)")
    try FileManager.default.createDirectory(at: profileCache, withIntermediateDirectories: true)
    for skill in skillNames {
        let skillDir = profileCache.appendingPathComponent("skills/\(skill)")
        try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
        let md = "---\nname: \(skill)\ndescription: Skill \(skill).\n---\n"
        try Data(md.utf8).write(to: skillDir.appendingPathComponent("SKILL.md"))
    }

    // Merge into installed_plugins.json (don't clobber other seeded plugins).
    let pluginsJSON = paths.profileInstalledPluginsJSON(id)
    try FileManager.default.createDirectory(
        at: pluginsJSON.deletingLastPathComponent(), withIntermediateDirectories: true)
    var root: [String: Any] = [:]
    if let existing = try? Data(contentsOf: pluginsJSON),
       let parsed = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] {
        root = parsed
    }
    root["version"] = 2
    var plugins = root["plugins"] as? [String: Any] ?? [:]
    plugins[pluginID] = [[
        "scope": "user",
        "version": version,
        "installPath": recordedInstallPath
    ]]
    root["plugins"] = plugins
    let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
    try data.write(to: pluginsJSON)
    return profileCache
}
