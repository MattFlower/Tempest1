import XCTest
@testable import Tempest

final class HookEventTests: XCTestCase {

    // MARK: - ActivityState Comparable

    func testNeedsInputIsHighestPriority() {
        let states: [ActivityState] = [.idle, .working, .needsInput]
        XCTAssertEqual(states.min(), .needsInput)
    }

    func testWorkingBeatsIdle() {
        let states: [ActivityState] = [.idle, .working]
        XCTAssertEqual(states.min(), .working)
    }

    func testSingleStateReturnsItself() {
        XCTAssertEqual([ActivityState.idle].min(), .idle)
    }

    func testEmptyArrayReturnsNil() {
        let states: [ActivityState] = []
        XCTAssertNil(states.min())
    }

    // MARK: - HookEvent Parsing

    func testParseValidEvent() throws {
        let json = """
        {"event_type":"pre_tool_use","pid":42301,"session_id":"abc-123"}
        """
        let event = try JSONDecoder().decode(HookEvent.self, from: Data(json.utf8))
        XCTAssertEqual(event.eventType, "pre_tool_use")
        XCTAssertEqual(event.pid, 42301)
        XCTAssertEqual(event.sessionID, "abc-123")
    }

    func testParseEventWithoutOptionalFields() throws {
        let json = """
        {"event_type":"session_start","pid":100}
        """
        let event = try JSONDecoder().decode(HookEvent.self, from: Data(json.utf8))
        XCTAssertEqual(event.eventType, "session_start")
        XCTAssertNil(event.sessionID)
        XCTAssertNil(event.cwd)
    }

    func testParseEventMissingRequiredFieldThrows() {
        let json = """
        {"event_type":"stop"}
        """
        XCTAssertThrowsError(try JSONDecoder().decode(HookEvent.self, from: Data(json.utf8)))
    }

    // MARK: - ActivityState from event type

    func testActivityStateFromEventType() {
        XCTAssertEqual(ActivityState.from(eventType: "session_start"), .working)
        XCTAssertEqual(ActivityState.from(eventType: "user_prompt"), .working)
        XCTAssertEqual(ActivityState.from(eventType: "pre_tool_use"), .working)
        XCTAssertEqual(ActivityState.from(eventType: "stop"), .idle)
        XCTAssertEqual(ActivityState.from(eventType: "idle_prompt"), .idle)
        XCTAssertEqual(ActivityState.from(eventType: "permission_request"), .needsInput)
        XCTAssertEqual(ActivityState.from(eventType: "permission_prompt"), .needsInput)
    }

    func testActivityStateFromUnknownEventDefaultsToWorking() {
        XCTAssertEqual(ActivityState.from(eventType: "unknown_event"), .working)
    }
}
