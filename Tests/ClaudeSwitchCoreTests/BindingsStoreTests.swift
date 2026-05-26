import XCTest
@testable import ClaudeSwitchCore

final class BindingsStoreTests: XCTestCase {
    func testLoadReturnsEmptyWhenFileMissing() throws {
        let store = BindingsStore(paths: makeTempHome(self))
        XCTAssertEqual(try store.load(), [])
    }

    func testSaveThenLoadRoundTrips() throws {
        let store = BindingsStore(paths: makeTempHome(self))
        let bindings = [
            Binding(prefix: "/Users/jafar/work", profileID: "A", label: "work"),
            Binding(prefix: "/Users/jafar/personal", profileID: "B", label: nil),
        ]
        try store.save(bindings)
        XCTAssertEqual(try store.load(), bindings)
    }

    func testAddInsertsNewBinding() throws {
        let store = BindingsStore(paths: makeTempHome(self))
        try store.add(Binding(prefix: "/x", profileID: "A"))
        XCTAssertEqual(try store.load(),
                       [Binding(prefix: "/x", profileID: "A")])
    }

    func testAddReplacesExistingBindingByPrefix() throws {
        let store = BindingsStore(paths: makeTempHome(self))
        try store.add(Binding(prefix: "/x", profileID: "A", label: "old"))
        try store.add(Binding(prefix: "/x", profileID: "B", label: "new"))
        XCTAssertEqual(try store.load(),
                       [Binding(prefix: "/x", profileID: "B", label: "new")])
    }

    func testRemoveByPrefix() throws {
        let store = BindingsStore(paths: makeTempHome(self))
        try store.add(Binding(prefix: "/x", profileID: "A"))
        try store.add(Binding(prefix: "/y", profileID: "B"))
        try store.remove(prefix: "/x")
        XCTAssertEqual(try store.load(),
                       [Binding(prefix: "/y", profileID: "B")])
    }

    func testRemoveMissingPrefixIsNoOp() throws {
        let store = BindingsStore(paths: makeTempHome(self))
        try store.add(Binding(prefix: "/y", profileID: "B"))
        XCTAssertNoThrow(try store.remove(prefix: "/nope"))
        XCTAssertEqual(try store.load(),
                       [Binding(prefix: "/y", profileID: "B")])
    }

    func testPrefixIsNormalizedOnAdd() throws {
        let store = BindingsStore(paths: makeTempHome(self))
        try store.add(Binding(prefix: "/foo/", profileID: "A"))
        XCTAssertEqual(try store.load().first?.prefix, "/foo")
    }

    func testAddWithDifferentTrailingSlashReplacesSameBinding() throws {
        let store = BindingsStore(paths: makeTempHome(self))
        try store.add(Binding(prefix: "/foo", profileID: "A"))
        try store.add(Binding(prefix: "/foo/", profileID: "B"))
        XCTAssertEqual(try store.load(),
                       [Binding(prefix: "/foo", profileID: "B")])
    }

    func testLoadReturnsEmptyOnMalformedFile() throws {
        let paths = makeTempHome(self)
        try FileManager.default.createDirectory(
            at: paths.switchRoot, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: paths.bindingsFile)
        let store = BindingsStore(paths: paths)
        XCTAssertEqual(try store.load(), [])
    }
}
