import XCTest
@testable import ClaudeSwitchCore

final class UsageServiceTests: XCTestCase {
    private func writeStats(_ object: [String: Any], for id: String, paths: Paths) throws {
        let dir = paths.profileDotClaude(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: dir.appendingPathComponent("stats-cache.json"))
    }

    func testReturnsNilWhenStatsCacheMissing() {
        let paths = makeTempHome(self)
        XCTAssertNil(UsageService(paths: paths).summary(forProfileID: "X"))
    }

    func testParsesTotalsAndLastComputed() throws {
        let paths = makeTempHome(self)
        try writeStats([
            "totalMessages": 1234,
            "totalSessions": 56,
            "lastComputedDate": "2026-05-26T01:00:00Z",
        ], for: "A", paths: paths)

        let summary = UsageService(paths: paths).summary(forProfileID: "A")
        XCTAssertEqual(summary?.totalMessages, 1234)
        XCTAssertEqual(summary?.totalSessions, 56)
        XCTAssertNotNil(summary?.lastComputed)
    }

    func testTreatsMissingFieldsAsZero() throws {
        let paths = makeTempHome(self)
        try writeStats(["version": 1], for: "A", paths: paths)
        let summary = UsageService(paths: paths).summary(forProfileID: "A")
        XCTAssertEqual(summary?.totalMessages, 0)
        XCTAssertEqual(summary?.totalSessions, 0)
        XCTAssertNil(summary?.lastComputed)
    }

    func testReturnsNilWhenStatsFileIsCorrupt() throws {
        let paths = makeTempHome(self)
        let dir = paths.profileDotClaude("A")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: dir.appendingPathComponent("stats-cache.json"))
        XCTAssertNil(UsageService(paths: paths).summary(forProfileID: "A"))
    }
}
