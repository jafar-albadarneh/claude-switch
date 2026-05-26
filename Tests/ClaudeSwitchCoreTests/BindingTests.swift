import XCTest
@testable import ClaudeSwitchCore

final class BindingTests: XCTestCase {
    func testNormalizeStripsTrailingSlash() {
        XCTAssertEqual(Binding.normalize("/foo/"), "/foo")
        XCTAssertEqual(Binding.normalize("/foo/bar/"), "/foo/bar")
    }

    func testNormalizePreservesRootSlash() {
        XCTAssertEqual(Binding.normalize("/"), "/")
    }

    func testNormalizeResolvesSymlinks() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("bnt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("real")
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createDirectory(
            at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: target)
        // The expected value also resolves /tmp → /private/tmp etc. on macOS.
        XCTAssertEqual(
            Binding.normalize(link.path),
            target.resolvingSymlinksInPath().path)
    }

    func testCodableRoundTrip() throws {
        let b = Binding(prefix: "/x", profileID: "p1", label: "work")
        let data = try JSONEncoder().encode(b)
        XCTAssertEqual(try JSONDecoder().decode(Binding.self, from: data), b)
    }
}
