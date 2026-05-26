import XCTest
@testable import ClaudeSwitchCore

final class DiagnosticLogTests: XCTestCase {
    private func tempLogURL() -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("claude-switch-log-tests")
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("diagnostic.log")
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        return url
    }

    func testLogCreatesFileAndWritesMessage() throws {
        let url = tempLogURL()
        let log = DiagnosticLog(at: url)
        log.log("hello world")
        let contents = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(contents.contains("hello world"))
    }

    func testLogAppendsAcrossCalls() throws {
        let url = tempLogURL()
        let log = DiagnosticLog(at: url)
        log.log("first")
        log.log("second")
        let contents = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(contents.contains("first"))
        XCTAssertTrue(contents.contains("second"))
        XCTAssertGreaterThan(
            contents.range(of: "second")!.lowerBound,
            contents.range(of: "first")!.lowerBound)
    }

    func testLogCreatesParentDirectoryIfMissing() throws {
        let url = tempLogURL()
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: url.deletingLastPathComponent().path))
        let log = DiagnosticLog(at: url)
        log.log("written")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testLogLinesIncludeATimestamp() throws {
        let url = tempLogURL()
        let log = DiagnosticLog(at: url)
        log.log("event")
        let contents = try String(contentsOf: url, encoding: .utf8)
        // Just look for a 4-digit year prefix, the format details aren't worth pinning.
        XCTAssertTrue(contents.range(of: #"\[20\d\d"#, options: .regularExpression) != nil)
    }
}
