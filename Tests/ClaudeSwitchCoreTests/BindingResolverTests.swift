import XCTest
@testable import ClaudeSwitchCore

final class BindingResolverTests: XCTestCase {
    private let work = Binding(prefix: "/Users/jafar/work", profileID: "W")
    private let workFoo = Binding(prefix: "/Users/jafar/work/foo", profileID: "WF")
    private let personal = Binding(prefix: "/Users/jafar/personal", profileID: "P")

    func testReturnsNilWhenNoBindings() {
        XCTAssertNil(BindingResolver.resolve(path: "/Users/jafar/anywhere", in: []))
    }

    func testReturnsNilWhenNothingMatches() {
        XCTAssertNil(BindingResolver.resolve(path: "/tmp/scratch", in: [work, personal]))
    }

    func testExactPathMatches() {
        XCTAssertEqual(
            BindingResolver.resolve(path: "/Users/jafar/work", in: [work]),
            work)
    }

    func testSubPathOfPrefixMatches() {
        XCTAssertEqual(
            BindingResolver.resolve(
                path: "/Users/jafar/work/foo/src/main.swift", in: [work]),
            work)
    }

    func testLongestPrefixWins() {
        XCTAssertEqual(
            BindingResolver.resolve(
                path: "/Users/jafar/work/foo/src", in: [work, workFoo, personal]),
            workFoo)
    }

    func testDoesNotMatchAcrossPathComponentBoundary() {
        // /Users/jafar/work is a prefix STRING of /Users/jafar/workspace,
        // but a different path component. Must NOT match.
        XCTAssertNil(BindingResolver.resolve(
            path: "/Users/jafar/workspace/x", in: [work]))
    }

    func testNormalizesIncomingPath() {
        // Trailing slash on the input shouldn't break the match.
        XCTAssertEqual(
            BindingResolver.resolve(
                path: "/Users/jafar/work/foo/", in: [work, workFoo]),
            workFoo)
    }
}
