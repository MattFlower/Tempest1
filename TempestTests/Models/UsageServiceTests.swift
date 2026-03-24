import XCTest
@testable import Tempest

final class UsageServiceTests: XCTestCase {

    func testParseDailyTotals() throws {
        let json = """
        {
          "daily": [],
          "totals": {
            "inputTokens": 288,
            "outputTokens": 20305,
            "cacheCreationTokens": 630463,
            "cacheReadTokens": 12684109,
            "totalCost": 8.853842849999994,
            "totalTokens": 13335165
          }
        }
        """.data(using: .utf8)!

        let result = try UsageService.parseResponse(json)
        let totals = try XCTUnwrap(result.dailyTotals)
        XCTAssertEqual(totals.inputTokens, 288)
        XCTAssertEqual(totals.outputTokens, 20305)
        XCTAssertEqual(totals.cacheReadTokens, 12684109)
        XCTAssertEqual(totals.totalCost, 8.853842849999994, accuracy: 0.001)
        XCTAssertTrue(result.projectBreakdowns.isEmpty)
    }

    func testParseWithInstances() throws {
        let json = """
        {
          "projects": {
            "-Users-me-code-project": [
              {
                "date": "2026-03-24",
                "inputTokens": 139,
                "outputTokens": 4448,
                "cacheCreationTokens": 149813,
                "cacheReadTokens": 1734468,
                "totalTokens": 1888868,
                "totalCost": 0.86118965
              }
            ],
            "-Users-me-code-other": [
              {
                "date": "2026-03-24",
                "inputTokens": 90,
                "outputTokens": 15071,
                "cacheCreationTokens": 362144,
                "cacheReadTokens": 13084314,
                "totalTokens": 13461619,
                "totalCost": 9.182993
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let result = try UsageService.parseResponse(json)
        // When --instances is used, totals key is absent; dailyTotals should be nil
        XCTAssertNil(result.dailyTotals)
        XCTAssertEqual(result.projectBreakdowns.count, 2)

        let project = try XCTUnwrap(result.projectBreakdowns["-Users-me-code-project"])
        XCTAssertEqual(project.inputTokens, 139)
        XCTAssertEqual(project.outputTokens, 4448)
        XCTAssertEqual(project.cacheReadTokens, 1734468)
        XCTAssertEqual(project.totalCost, 0.86118965, accuracy: 0.001)
    }

    func testParseEmptyResponse() throws {
        let json = "[]".data(using: .utf8)!
        XCTAssertThrowsError(try UsageService.parseResponse(json))
    }

    func testParseDailyWithInstances() throws {
        let json = """
        {
          "projects": {
            "-Users-me-code-a": [
              {
                "date": "2026-03-24",
                "inputTokens": 100,
                "outputTokens": 200,
                "cacheCreationTokens": 300,
                "cacheReadTokens": 400,
                "totalTokens": 1000,
                "totalCost": 1.50
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let result = try UsageService.parseResponse(json)
        XCTAssertEqual(result.projectBreakdowns.count, 1)
    }
}
