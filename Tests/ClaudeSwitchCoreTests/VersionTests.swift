import XCTest
@testable import ClaudeSwitchCore

final class VersionTests: XCTestCase {
    func testVersionIsSet() {
        XCTAssertFalse(ClaudeSwitchCore.version.isEmpty)
    }
}
