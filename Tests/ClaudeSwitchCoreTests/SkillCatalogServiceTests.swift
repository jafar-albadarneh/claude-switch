import XCTest
@testable import ClaudeSwitchCore

final class SkillCatalogServiceTests: XCTestCase {

    private func makeService(_ testCase: XCTestCase) -> (SkillCatalogService, ProfileStore, Paths) {
        let paths = makeTempHome(testCase)
        let store = ProfileStore(paths: paths)
        try! store.ensureDirectories()
        let service = SkillCatalogService(paths: paths, store: store)
        return (service, store, paths)
    }

    // MARK: - Plugins

    func testListsPluginsWithEnablementAndRebasedSkills() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        try seedPluginCache(
            paths: paths, id: "p1", pluginID: "superpowers@official",
            version: "5.1.0", skillNames: ["brainstorming", "tdd"])
        try seedSettingsJSON(paths: paths, id: "p1", json: """
        { "enabledPlugins": { "superpowers@official": true } }
        """)

        let plugins = try service.plugins(profileID: "p1")
        XCTAssertEqual(plugins.count, 1)
        let p = plugins[0]
        XCTAssertEqual(p.id, "superpowers@official")
        XCTAssertEqual(p.name, "superpowers")
        XCTAssertEqual(p.marketplace, "official")
        XCTAssertTrue(p.isEnabled)
        XCTAssertEqual(p.skillNames, ["brainstorming", "tdd"])
        // installPath was rebased onto the profile's config/.claude tree.
        XCTAssertTrue(p.installPath?.contains("/profiles/p1/config/.claude/") ?? false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: p.installPath ?? ""))
    }

    func testDetectsPluginComponentsForContribution() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        // MCP-only plugin (a .mcp.json at the root, no skills) — like context7.
        let mcpDir = try seedPluginCache(
            paths: paths, id: "p1", pluginID: "context7@official", version: "1.0.0")
        try Data("{\"mcpServers\":{}}".utf8).write(to: mcpDir.appendingPathComponent(".mcp.json"))
        // Skills + commands + MCP-in-manifest plugin — like beads.
        let beadsDir = try seedPluginCache(
            paths: paths, id: "p1", pluginID: "beads@market", version: "1.0.0",
            skillNames: ["beads"])
        let cmds = beadsDir.appendingPathComponent("commands")
        try FileManager.default.createDirectory(at: cmds, withIntermediateDirectories: true)
        try Data("# cmd".utf8).write(to: cmds.appendingPathComponent("do.md"))
        try Data("{\"name\":\"beads\",\"mcpServers\":{},\"hooks\":{}}".utf8)
            .write(to: beadsDir.appendingPathComponent("plugin.json"))
        // Bare plugin (only a README) — like csharp-lsp.
        _ = try seedPluginCache(paths: paths, id: "p1", pluginID: "csharp-lsp@official", version: "1.0.0")

        let plugins = try service.plugins(profileID: "p1")
        let byID = Dictionary(uniqueKeysWithValues: plugins.map { ($0.id, $0) })

        XCTAssertEqual(byID["context7@official"]?.contributionSummary, "MCP server")
        XCTAssertEqual(byID["beads@market"]?.contributionSummary, "1 skill \u{00B7} MCP server \u{00B7} commands \u{00B7} hooks")
        XCTAssertEqual(byID["csharp-lsp@official"]?.contributionSummary, "Plugin")
    }

    func testPluginAbsentFromEnabledMapReadsAsDisabled() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        try seedPluginCache(paths: paths, id: "p1", pluginID: "beads@market", version: "1.0.0")
        // No settings.json at all.
        let plugins = try service.plugins(profileID: "p1")
        XCTAssertEqual(plugins.first?.isEnabled, false)
    }

    // MARK: - Skills

    func testListsPersonalAndPluginSkills() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        try seedSkill(paths: paths, id: "p1", name: "onecontext", frontmatter: """
        ---
        name: onecontext
        description: Search past conversations.
        ---
        """)
        try seedPluginCache(
            paths: paths, id: "p1", pluginID: "superpowers@official",
            version: "5.1.0", skillNames: ["brainstorming"])
        try seedSettingsJSON(paths: paths, id: "p1", json: """
        { "enabledPlugins": { "superpowers@official": true },
          "skillOverrides": { "brainstorming": "off" } }
        """)

        let skills = try service.skills(profileID: "p1")
        let personal = skills.first { $0.name == "onecontext" }
        XCTAssertEqual(personal?.summary, "Search past conversations.")
        XCTAssertEqual(personal?.isEnabled, true)
        if case .personal = personal?.source {} else { XCTFail("expected personal source") }

        let pluginSkill = skills.first { $0.name == "brainstorming" }
        XCTAssertEqual(pluginSkill?.isEnabled, false)  // skillOverrides off
        if case .plugin(_, let enabled) = pluginSkill?.source {
            XCTAssertTrue(enabled)  // plugin itself is on
        } else { XCTFail("expected plugin source") }
    }

    func testProjectSkillsIncludedWhenProjectGiven() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        let projectDir = paths.home.appendingPathComponent("repo")
        let skillDir = projectDir.appendingPathComponent(".claude/skills/deploy")
        try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try Data("---\nname: deploy\ndescription: Ship it.\n---\n".utf8)
            .write(to: skillDir.appendingPathComponent("SKILL.md"))

        let skills = try service.skills(profileID: "p1", projectPath: projectDir.path)
        let deploy = try XCTUnwrap(skills.first { $0.name == "deploy" })
        if case .project(let path) = deploy.source {
            XCTAssertEqual(path, projectDir.path)
        } else { XCTFail("expected project source") }
    }

    // MARK: - Toggles

    func testSetPluginWritesEnabledPluginsPreservingOtherKeys() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        try seedSettingsJSON(paths: paths, id: "p1", json: """
        { "model": "claude-x", "hooks": { "Stop": [] },
          "enabledPlugins": { "a@m": true } }
        """)

        try service.setPlugin(id: "b@m", enabled: true, profileID: "p1")
        try service.setPlugin(id: "a@m", enabled: false, profileID: "p1")

        let settings = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileSettingsJSON("p1")))
        let plugins = try XCTUnwrap(settings["enabledPlugins"] as? [String: Any])
        XCTAssertEqual(plugins["b@m"] as? Bool, true)
        XCTAssertEqual(plugins["a@m"] as? Bool, false)
        // Unrelated keys survive.
        XCTAssertEqual(settings["model"] as? String, "claude-x")
        XCTAssertNotNil(settings["hooks"])
    }

    func testSetSkillTogglesOverride() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        try store.setActiveProfileID("p1")  // active → adopted layout (config/.claude/)
        let skill = SkillEntry(name: "investigate", source: .personal, isEnabled: true)

        // Disable -> "off".
        try service.setSkill(skill, enabled: false, profileID: "p1")
        var settings = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileSettingsJSON("p1")))
        XCTAssertEqual((settings["skillOverrides"] as? [String: Any])?["investigate"] as? String, "off")

        // Enable -> key removed.
        try service.setSkill(skill, enabled: true, profileID: "p1")
        settings = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileSettingsJSON("p1")))
        XCTAssertNil((settings["skillOverrides"] as? [String: Any])?["investigate"])
    }

    func testSetSkillCreatesSettingsWhenMissing() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        try store.setActiveProfileID("p1")  // active → adopted layout
        // No settings.json yet.
        let skill = SkillEntry(name: "qa", source: .personal, isEnabled: true)
        try service.setSkill(skill, enabled: false, profileID: "p1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.profileSettingsJSON("p1").path))
    }

    // MARK: - Layout routing (config/.claude vs config/ root)

    /// A parallel-bound account (added via CLAUDE_CONFIG_DIR) keeps its Claude
    /// install at `config/` root, not `config/.claude/`. Discovery must read it
    /// there — this is the Babilgames case that previously showed empty.
    func testReadsConfigRootLayoutForBoundAccount() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "bound")  // inactive
        let configRoot = paths.profileConfigDir("bound")
        let skillDir = configRoot.appendingPathComponent("skills/my-skill")
        try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try Data("---\nname: my-skill\ndescription: Bound skill.\n---\n".utf8)
            .write(to: skillDir.appendingPathComponent("SKILL.md"))
        try Data("{ \"skillOverrides\": { \"my-skill\": \"off\" } }".utf8)
            .write(to: configRoot.appendingPathComponent("settings.json"))

        let skills = try service.skills(profileID: "bound")
        let mine = try XCTUnwrap(skills.first { $0.name == "my-skill" })
        XCTAssertEqual(mine.summary, "Bound skill.")
        XCTAssertEqual(mine.isEnabled, false)  // read from config/settings.json

        // Toggle writes back to config/ root, where Claude actually reads it.
        try service.setSkill(mine, enabled: true, profileID: "bound")
        let settings = try XCTUnwrap(JSONFileEditor.readObject(
            at: configRoot.appendingPathComponent("settings.json")))
        XCTAssertNil((settings["skillOverrides"] as? [String: Any])?["my-skill"])
    }

    /// A fresh account (nothing in either layout) defaults writes to config/
    /// root (the CLAUDE_CONFIG_DIR target for added accounts).
    func testFreshBoundAccountWritesToConfigRoot() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "fresh")  // inactive, nothing seeded
        let skill = SkillEntry(name: "x", source: .personal, isEnabled: true)
        try service.setSkill(skill, enabled: false, profileID: "fresh")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.profileConfigDir("fresh").appendingPathComponent("settings.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileSettingsJSON("fresh").path))
    }

    // MARK: - Delete / uninstall

    func testDeletePersonalSkillRemovesDirAndOverride() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        try seedSkill(paths: paths, id: "p1", name: "old", frontmatter: "---\nname: old\n---\n")
        try seedSkill(paths: paths, id: "p1", name: "keep", frontmatter: "---\nname: keep\n---\n")
        try seedSettingsJSON(paths: paths, id: "p1", json: """
        { "model": "x", "skillOverrides": { "old": "off" } }
        """)

        let skill = SkillEntry(name: "old", source: .personal, isEnabled: false)
        try service.deleteSkill(skill, profileID: "p1")

        XCTAssertFalse(FileManager.default.fileExists(
            atPath: paths.profileSkillsDir("p1").appendingPathComponent("old").path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.profileSkillsDir("p1").appendingPathComponent("keep").path))
        let settings = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileSettingsJSON("p1")))
        XCTAssertNil((settings["skillOverrides"] as? [String: Any])?["old"])
        XCTAssertEqual(settings["model"] as? String, "x")  // sibling key survives
    }

    func testDeleteNonPersonalSkillThrows() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        let pluginSkill = SkillEntry(
            name: "brainstorming",
            source: .plugin(pluginID: "superpowers@official", pluginEnabled: true),
            isEnabled: true)
        XCTAssertThrowsError(try service.deleteSkill(pluginSkill, profileID: "p1")) { error in
            XCTAssertEqual(error as? SkillCatalogError, .notDeletable(name: "brainstorming"))
        }
    }

    func testUninstallPluginRemovesInventoryEnablementAndCache() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        let cacheDir = try seedPluginCache(
            paths: paths, id: "p1", pluginID: "superpowers@official",
            version: "5.1.0", skillNames: ["brainstorming"])
        // A second plugin from the SAME marketplace, to prove we don't nuke siblings.
        try seedPluginCache(
            paths: paths, id: "p1", pluginID: "other@official", version: "1.0.0")
        try seedSettingsJSON(paths: paths, id: "p1", json: """
        { "enabledPlugins": { "superpowers@official": true, "other@official": true } }
        """)

        try service.uninstallPlugin(id: "superpowers@official", profileID: "p1")

        // enabledPlugins entry gone, sibling kept.
        let settings = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileSettingsJSON("p1")))
        let plugins = try XCTUnwrap(settings["enabledPlugins"] as? [String: Any])
        XCTAssertNil(plugins["superpowers@official"])
        XCTAssertEqual(plugins["other@official"] as? Bool, true)

        // installed_plugins.json entry gone, sibling kept.
        let inv = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileInstalledPluginsJSON("p1")))
        let invPlugins = try XCTUnwrap(inv["plugins"] as? [String: Any])
        XCTAssertNil(invPlugins["superpowers@official"])
        XCTAssertNotNil(invPlugins["other@official"])

        // Cache dir removed; the marketplace dir (shared) still exists.
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheDir.path))
        XCTAssertEqual(try service.plugins(profileID: "p1").map(\.id), ["other@official"])
    }
}
