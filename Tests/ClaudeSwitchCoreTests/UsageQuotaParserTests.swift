import XCTest
@testable import ClaudeSwitchCore

final class UsageQuotaParserTests: XCTestCase {
    func testParsesFiveHourAndSevenDayUtilization() throws {
        let json = #"""
        {
            "five_hour": {
                "utilization": 3.0,
                "resets_at": "2026-05-26T15:00:00.289620+00:00"
            },
            "seven_day": {
                "utilization": 1.0,
                "resets_at": "2026-06-02T07:00:00.289642+00:00"
            }
        }
        """#
        let quota = try XCTUnwrap(UsageQuotaParser.parse(Data(json.utf8)))
        XCTAssertEqual(quota.fiveHourUtilization, 3.0, accuracy: 0.01)
        XCTAssertEqual(quota.sevenDayUtilization, 1.0, accuracy: 0.01)
        XCTAssertNotNil(quota.fiveHourResetsAt)
        XCTAssertNotNil(quota.sevenDayResetsAt)
    }

    func testTreatsMissingBlocksAsZero() throws {
        let json = #"{ "five_hour": null, "seven_day": { "utilization": null, "resets_at": null } }"#
        let quota = try XCTUnwrap(UsageQuotaParser.parse(Data(json.utf8)))
        XCTAssertEqual(quota.fiveHourUtilization, 0, accuracy: 0.01)
        XCTAssertEqual(quota.sevenDayUtilization, 0, accuracy: 0.01)
        XCTAssertNil(quota.fiveHourResetsAt)
        XCTAssertNil(quota.sevenDayResetsAt)
    }

    func testReturnsNilForGarbageJSON() {
        XCTAssertNil(UsageQuotaParser.parse(Data("not json".utf8)))
    }
}
