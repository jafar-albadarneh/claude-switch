import XCTest
@testable import ClaudeSwitchCore

final class DisabledMcpStoreTests: XCTestCase {
    private func makeStore(_ testCase: XCTestCase) -> (DisabledMcpStore, Paths) {
        let paths = makeTempHome(testCase)
        try! FileManager.default.createDirectory(
            at: paths.profileDir("p1"), withIntermediateDirectories: true)
        return (DisabledMcpStore(paths: paths), paths)
    }

    func testLoadMissingIsEmpty() {
        let (store, _) = makeStore(self)
        XCTAssertTrue(store.load(profileID: "p1").isEmpty)
    }

    func testStashAndLoadRoundTrip() throws {
        let (store, _) = makeStore(self)
        let def: [String: Any] = [
            "type": "stdio", "command": "npx",
            "args": ["-y", "server"], "env": ["TOKEN": "x"]
        ]
        try store.stash(name: "ctx", definition: def, profileID: "p1")

        let loaded = store.load(profileID: "p1")
        XCTAssertEqual(loaded["ctx"]?["command"] as? String, "npx")
        XCTAssertEqual(loaded["ctx"]?["args"] as? [String], ["-y", "server"])
        XCTAssertEqual((loaded["ctx"]?["env"] as? [String: Any])?["TOKEN"] as? String, "x")
    }

    func testRemoveStashReturnsDefinitionAndClears() throws {
        let (store, _) = makeStore(self)
        try store.stash(name: "ctx", definition: ["command": "npx"], profileID: "p1")
        try store.stash(name: "other", definition: ["command": "node"], profileID: "p1")

        let removed = try store.removeStash(name: "ctx", profileID: "p1")
        XCTAssertEqual(removed?["command"] as? String, "npx")

        let loaded = store.load(profileID: "p1")
        XCTAssertNil(loaded["ctx"])
        XCTAssertEqual(loaded["other"]?["command"] as? String, "node")
    }

    func testRemoveMissingStashReturnsNil() throws {
        let (store, _) = makeStore(self)
        XCTAssertNil(try store.removeStash(name: "ghost", profileID: "p1"))
    }
}
