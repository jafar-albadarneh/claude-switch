import XCTest
@testable import ClaudeSwitchCore

final class ClaudeBinaryResolverTests: XCTestCase {
    func testPrefersAbsoluteExecutablePathFromShellProbe() {
        let resolved = ClaudeBinaryResolver.resolve(
            home: "/Users/omar",
            shellProbe: { "/Users/omar/.local/bin/claude\n" },
            isExecutable: { $0 == "/Users/omar/.local/bin/claude" })
        XCTAssertEqual(resolved, "/Users/omar/.local/bin/claude")
    }

    func testIgnoresBareNameFromShellProbeAndFallsBackToKnownPath() {
        // A shell function/alias prints a bare name; not a usable path.
        let resolved = ClaudeBinaryResolver.resolve(
            home: "/Users/omar",
            shellProbe: { "claude" },
            isExecutable: { $0 == "/Users/omar/.local/bin/claude" })
        XCTAssertEqual(resolved, "/Users/omar/.local/bin/claude")
    }

    func testFallsBackToKnownPathsWhenShellProbeFails() {
        // The friend's exact case: claude in ~/.local/bin, shell probe yields nothing.
        let resolved = ClaudeBinaryResolver.resolve(
            home: "/Users/omarrida",
            shellProbe: { nil },
            isExecutable: { $0 == "/Users/omarrida/.local/bin/claude" })
        XCTAssertEqual(resolved, "/Users/omarrida/.local/bin/claude")
    }

    func testHomebrewPathResolvesWhenShellProbeFails() {
        let resolved = ClaudeBinaryResolver.resolve(
            home: "/Users/omar",
            shellProbe: { nil },
            isExecutable: { $0 == "/opt/homebrew/bin/claude" })
        XCTAssertEqual(resolved, "/opt/homebrew/bin/claude")
    }

    func testReturnsNilWhenNothingResolves() {
        let resolved = ClaudeBinaryResolver.resolve(
            home: "/Users/omar",
            shellProbe: { nil },
            isExecutable: { _ in false })
        XCTAssertNil(resolved)
    }

    func testRejectsProbedPathThatIsNotExecutable() {
        let resolved = ClaudeBinaryResolver.resolve(
            home: "/Users/omar",
            shellProbe: { "/some/stale/claude" },
            isExecutable: { _ in false })
        XCTAssertNil(resolved)
    }
}
