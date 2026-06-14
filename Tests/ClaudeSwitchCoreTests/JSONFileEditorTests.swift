import XCTest
@testable import ClaudeSwitchCore

final class JSONFileEditorTests: XCTestCase {

    private func tempDir(_ testCase: XCTestCase) -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("json-editor-tests")
            .appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// A fixture mirroring the messy reality of ~/.claude.json: many top-level
    /// keys, nested objects/arrays, ints, doubles, bools, and null.
    private func writeFixture(_ url: URL) throws {
        let json = """
        {
          "numStartups": 42,
          "autoUpdates": true,
          "installMethod": "brew",
          "ratio": 0.75,
          "nothing": null,
          "tipsHistory": ["a", "b", "c"],
          "mcpServers": {
            "context7": { "type": "stdio", "command": "npx", "args": ["-y", "ctx"] }
          },
          "projects": {
            "/Users/x/app": {
              "allowedTools": ["Read", "Bash"],
              "lastCost": 1.23,
              "disabledMcpServers": ["plugin:foo:bar"],
              "enabledMcpjsonServers": []
            }
          }
        }
        """
        try Data(json.utf8).write(to: url)
    }

    func testReadMissingReturnsNil() throws {
        let url = tempDir(self).appendingPathComponent("missing.json")
        XCTAssertNil(try JSONFileEditor.readObject(at: url))
    }

    func testReadEmptyReturnsNil() throws {
        let url = tempDir(self).appendingPathComponent("empty.json")
        try Data().write(to: url)
        XCTAssertNil(try JSONFileEditor.readObject(at: url))
    }

    func testReadNonObjectThrows() throws {
        let url = tempDir(self).appendingPathComponent("array.json")
        try Data("[1, 2, 3]".utf8).write(to: url)
        XCTAssertThrowsError(try JSONFileEditor.readObject(at: url)) { error in
            XCTAssertEqual(error as? JSONFileEditorError, .notAnObject(path: url.path))
        }
    }

    func testModifyPreservesUnrelatedKeys() throws {
        let url = tempDir(self).appendingPathComponent("config.json")
        try writeFixture(url)

        let wrote = try JSONFileEditor.modifyObject(at: url) { obj in
            var servers = obj["mcpServers"] as? [String: Any] ?? [:]
            servers.removeValue(forKey: "context7")
            obj["mcpServers"] = servers
        }
        XCTAssertTrue(wrote)

        let after = try XCTUnwrap(try JSONFileEditor.readObject(at: url))
        // The mutated subtree changed...
        XCTAssertTrue((after["mcpServers"] as? [String: Any])?.isEmpty ?? false)
        // ...but everything else survived, including types and nested structure.
        XCTAssertEqual(after["numStartups"] as? Int, 42)
        XCTAssertEqual(after["autoUpdates"] as? Bool, true)
        XCTAssertEqual(after["ratio"] as? Double, 0.75)
        XCTAssertTrue(after["nothing"] is NSNull)
        XCTAssertEqual(after["tipsHistory"] as? [String], ["a", "b", "c"])
        let projects = try XCTUnwrap(after["projects"] as? [String: Any])
        let app = try XCTUnwrap(projects["/Users/x/app"] as? [String: Any])
        XCTAssertEqual(app["allowedTools"] as? [String], ["Read", "Bash"])
        XCTAssertEqual(app["lastCost"] as? Double, 1.23)
        XCTAssertEqual(app["disabledMcpServers"] as? [String], ["plugin:foo:bar"])
    }

    func testNoOpModifySkipsWrite() throws {
        let url = tempDir(self).appendingPathComponent("config.json")
        try writeFixture(url)
        let before = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date

        let wrote = try JSONFileEditor.modifyObject(at: url) { _ in
            // touch nothing
        }
        XCTAssertFalse(wrote)
        let after = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        XCTAssertEqual(before, after)
    }

    func testCreateIfMissingStartsFromEmpty() throws {
        let url = tempDir(self).appendingPathComponent("settings.json")
        let wrote = try JSONFileEditor.modifyObject(at: url, createIfMissing: true) { obj in
            var plugins = obj["enabledPlugins"] as? [String: Any] ?? [:]
            plugins["beads@market"] = true
            obj["enabledPlugins"] = plugins
        }
        XCTAssertTrue(wrote)
        let after = try XCTUnwrap(try JSONFileEditor.readObject(at: url))
        XCTAssertEqual((after["enabledPlugins"] as? [String: Any])?["beads@market"] as? Bool, true)
    }

    func testMissingFileWithoutCreateThrows() throws {
        let url = tempDir(self).appendingPathComponent("nope.json")
        XCTAssertThrowsError(try JSONFileEditor.modifyObject(at: url) { _ in }) { error in
            XCTAssertEqual(error as? JSONFileEditorError, .missingFile(path: url.path))
        }
    }

    func testPreservesPosixPermissions() throws {
        let url = tempDir(self).appendingPathComponent("config.json")
        try writeFixture(url)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o600))], ofItemAtPath: url.path)

        _ = try JSONFileEditor.modifyObject(at: url) { obj in
            obj["touched"] = true
        }
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.int16Value, Int16(0o600))
    }
}
