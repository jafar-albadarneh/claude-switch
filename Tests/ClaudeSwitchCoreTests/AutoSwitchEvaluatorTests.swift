import XCTest
@testable import ClaudeSwitchCore

final class AutoSwitchEvaluatorTests: XCTestCase {
    private func profile(_ id: String, email: String? = nil) -> Profile {
        Profile(id: id, emailAddress: email ?? "\(id)@x.com")
    }
    private func quota(_ fiveHour: Double, sevenDay: Double = 0) -> UsageQuota {
        UsageQuota(fiveHourUtilization: fiveHour, sevenDayUtilization: sevenDay)
    }

    func testStayWhenActiveUnderThreshold() {
        let decision = AutoSwitchEvaluator.evaluate(
            activeProfileID: "A",
            profiles: [profile("A"), profile("B")],
            quotas: ["A": quota(50), "B": quota(10)],
            thresholdPercent: 95)
        XCTAssertEqual(decision, .stay)
    }

    func testStayWhenActiveQuotaUnknown() {
        // Without a recent quota fetch for the active profile we can't
        // make a decision; don't switch on missing data.
        let decision = AutoSwitchEvaluator.evaluate(
            activeProfileID: "A",
            profiles: [profile("A"), profile("B")],
            quotas: ["B": quota(10)],
            thresholdPercent: 95)
        XCTAssertEqual(decision, .stay)
    }

    func testSwitchesToLowestAvailableAlternative() {
        let decision = AutoSwitchEvaluator.evaluate(
            activeProfileID: "A",
            profiles: [profile("A"), profile("B"), profile("C"), profile("D")],
            quotas: ["A": quota(99), "B": quota(80), "C": quota(20), "D": quota(40)],
            thresholdPercent: 95)
        XCTAssertEqual(decision, .switchTo(profileID: "C"))
    }

    func testNoViableTargetWhenAllProfilesAlsoDepleted() {
        let decision = AutoSwitchEvaluator.evaluate(
            activeProfileID: "A",
            profiles: [profile("A"), profile("B")],
            quotas: ["A": quota(99), "B": quota(98)],
            thresholdPercent: 95)
        XCTAssertEqual(decision, .noViableTarget)
    }

    func testNoViableTargetWhenAlternativesHaveNoKnownQuota() {
        let decision = AutoSwitchEvaluator.evaluate(
            activeProfileID: "A",
            profiles: [profile("A"), profile("B")],
            quotas: ["A": quota(99)],   // B's quota not in cache
            thresholdPercent: 95)
        XCTAssertEqual(decision, .noViableTarget)
    }

    func testSevenDayDepletionAlsoTriggersSwitch() {
        // Pretty common case: 5h is fine but the 7-day cap is hit.
        let decision = AutoSwitchEvaluator.evaluate(
            activeProfileID: "A",
            profiles: [profile("A"), profile("B")],
            quotas: ["A": quota(20, sevenDay: 98), "B": quota(10, sevenDay: 5)],
            thresholdPercent: 95)
        XCTAssertEqual(decision, .switchTo(profileID: "B"))
    }
}
