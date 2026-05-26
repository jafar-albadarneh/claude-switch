import XCTest
@testable import ClaudeSwitchCore

final class ProfileStoreTests: XCTestCase {
    func testSaveThenLoadRoundTrips() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        let p = Profile(id: "a", emailAddress: "a@b.com", displayName: "A")
        try store.save(p)
        XCTAssertEqual(try store.load(id: "a"), p)
    }

    func testSaveCreatesProfileDirectory() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "a", emailAddress: "a@b.com"))
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(
            atPath: paths.profileDir("a").path, isDirectory: &isDir)
        XCTAssertTrue(exists)
        XCTAssertTrue(isDir.boolValue)
    }

    func testLoadMissingThrows() {
        let store = ProfileStore(paths: makeTempHome(self))
        XCTAssertThrowsError(try store.load(id: "nope"))
    }

    func testAllProfilesSortedByCreatedAt() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        let older = Profile(id: "old", emailAddress: "o@b.com",
                            createdAt: Date(timeIntervalSince1970: 100))
        let newer = Profile(id: "new", emailAddress: "n@b.com",
                            createdAt: Date(timeIntervalSince1970: 200))
        try store.save(newer)
        try store.save(older)
        XCTAssertEqual(try store.allProfiles().map(\.id), ["old", "new"])
    }

    func testActiveProfileIDNilByDefault() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        XCTAssertNil(try store.activeProfileID())
    }

    func testSetAndGetActiveProfileID() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        try store.setActiveProfileID("a")
        XCTAssertEqual(try store.activeProfileID(), "a")
    }

    func testAutoSwitchEnabledDefaultsToFalse() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        XCTAssertFalse(try store.autoSwitchEnabled())
    }

    func testSetAutoSwitchEnabledPersists() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        try store.setAutoSwitchEnabled(true)
        XCTAssertTrue(try store.autoSwitchEnabled())
    }

    func testSetAutoSwitchEnabledDoesNotClobberActiveProfileID() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        try store.setActiveProfileID("X")
        try store.setAutoSwitchEnabled(true)
        XCTAssertEqual(try store.activeProfileID(), "X")
        XCTAssertTrue(try store.autoSwitchEnabled())
    }

    func testSetActiveProfileIDDoesNotClobberAutoSwitch() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        try store.setAutoSwitchEnabled(true)
        try store.setActiveProfileID("X")
        XCTAssertEqual(try store.activeProfileID(), "X")
        XCTAssertTrue(try store.autoSwitchEnabled())
    }

    func testDeleteProfileRemovesDirectory() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "a", emailAddress: "a@b.com"))
        try store.deleteProfile(id: "a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileDir("a").path))
    }
}
