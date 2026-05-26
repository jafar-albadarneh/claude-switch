import Foundation
import XCTest
@testable import ClaudeSwitchCore

/// Creates a unique temporary home directory and returns `Paths` rooted at it.
/// The directory is removed automatically when the test finishes.
func makeTempHome(_ testCase: XCTestCase) -> Paths {
    let home = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("claude-switch-tests")
        .appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    testCase.addTeardownBlock {
        try? FileManager.default.removeItem(at: home)
    }
    return Paths(home: home)
}
