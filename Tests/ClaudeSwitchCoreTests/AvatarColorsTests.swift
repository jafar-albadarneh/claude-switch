import XCTest
@testable import ClaudeSwitchCore

final class AvatarColorsTests: XCTestCase {
    func testPaletteHasAtLeastFourColors() {
        XCTAssertGreaterThanOrEqual(AvatarColors.palette.count, 4)
    }

    func testPickIsStableForTheSameSeed() {
        XCTAssertEqual(
            AvatarColors.pick(seed: "jafar@babilgames.com"),
            AvatarColors.pick(seed: "jafar@babilgames.com"))
    }

    func testDifferentSeedsCanProduceDifferentColors() {
        let colors = Set(["a@x.com", "b@x.com", "c@x.com", "d@x.com", "e@x.com", "f@x.com"]
            .map { AvatarColors.pick(seed: $0) })
        XCTAssertGreaterThan(colors.count, 1)
    }

    func testAllPickedColorsAreInThePalette() {
        for seed in ["a", "b", "longer-seed", "x@y.com", "user@example.com"] {
            XCTAssertTrue(AvatarColors.palette.contains(AvatarColors.pick(seed: seed)))
        }
    }
}
