import XCTest
@testable import ClaudeSwitchCore

final class CLISymlinkTests: XCTestCase {
    private func makeHome(_ testCase: XCTestCase) -> URL {
        let home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cli-symlink-tests")
            .appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    /// A real, executable file to act as the CLI binary target.
    private func makeExecutable(in dir: URL, named name: String) -> URL {
        let url = dir.appendingPathComponent(name)
        FileManager.default.createFile(
            atPath: url.path, contents: Data("#!/bin/sh\n".utf8),
            attributes: [.posixPermissions: NSNumber(value: Int16(0o755))])
        return url
    }

    func testRepairCreatesSymlinkWhenMissing() throws {
        let home = makeHome(self)
        let app = home.appendingPathComponent("App.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let cli = makeExecutable(in: app, named: "claude-switch")

        XCTAssertTrue(CLISymlink.repair(home: home, target: cli))
        XCTAssertTrue(CLISymlink.resolvesToValidExecutable(home: home))
        let dest = try FileManager.default.destinationOfSymbolicLink(
            atPath: CLISymlink.url(home: home).path)
        XCTAssertEqual(URL(fileURLWithPath: dest).resolvingSymlinksInPath().path,
                       cli.resolvingSymlinksInPath().path)
    }

    func testRepairIsNoOpWhenAlreadyCorrect() throws {
        let home = makeHome(self)
        let app = home.appendingPathComponent("App.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let cli = makeExecutable(in: app, named: "claude-switch")

        XCTAssertTrue(CLISymlink.repair(home: home, target: cli))
        XCTAssertFalse(CLISymlink.repair(home: home, target: cli))  // second call no-ops
    }

    func testDanglingSymlinkReadsAsInvalidAndGetsRepointed() throws {
        let home = makeHome(self)
        // Old app's CLI: create symlink, then delete the target (simulates a
        // brew cask uninstall deleting the app the symlink pointed at).
        let oldApp = home.appendingPathComponent("Old.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: oldApp, withIntermediateDirectories: true)
        let oldCli = makeExecutable(in: oldApp, named: "claude-switch")
        XCTAssertTrue(CLISymlink.repair(home: home, target: oldCli))
        try FileManager.default.removeItem(at: home.appendingPathComponent("Old.app"))

        // Now dangling → reads as invalid (this is the silent-breakage state).
        XCTAssertFalse(CLISymlink.resolvesToValidExecutable(home: home))

        // Self-heal to the current app re-points it and restores validity.
        let newApp = home.appendingPathComponent("New.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: newApp, withIntermediateDirectories: true)
        let newCli = makeExecutable(in: newApp, named: "claude-switch")
        XCTAssertTrue(CLISymlink.repair(home: home, target: newCli))
        XCTAssertTrue(CLISymlink.resolvesToValidExecutable(home: home))
    }

    func testResolvesFalseWhenNoSymlink() {
        let home = makeHome(self)
        XCTAssertFalse(CLISymlink.resolvesToValidExecutable(home: home))
    }
}
