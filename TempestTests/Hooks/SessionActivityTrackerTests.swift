import XCTest
@testable import Tempest

@MainActor
final class SessionActivityTrackerTests: XCTestCase {

    func testSessionStartSetsWorking() {
        let tracker = SessionActivityTracker()
        let event = makeEvent(type: "session_start", pid: 100)
        tracker.handleEvent(event)
        XCTAssertEqual(tracker.activityState(for: 100), .working)
    }

    func testStopSetsIdle() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "stop", pid: 100))
        XCTAssertEqual(tracker.activityState(for: 100), .idle)
    }

    func testPermissionRequestSetsNeedsInput() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "permission_request", pid: 100))
        XCTAssertEqual(tracker.activityState(for: 100), .needsInput)
    }

    func testUserPromptTransitionsFromNeedsInputToWorking() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "permission_request", pid: 100))
        tracker.handleEvent(makeEvent(type: "user_prompt", pid: 100))
        XCTAssertEqual(tracker.activityState(for: 100), .working)
    }

    func testSessionEndRemovesSession() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "session_end", pid: 100))
        XCTAssertNil(tracker.activityState(for: 100))
    }

    func testMultipleSessionsTrackedIndependently() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "session_start", pid: 200))
        tracker.handleEvent(makeEvent(type: "stop", pid: 100))
        XCTAssertEqual(tracker.activityState(for: 100), .idle)
        XCTAssertEqual(tracker.activityState(for: 200), .working)
    }

    func testUnknownPIDReturnsNil() {
        let tracker = SessionActivityTracker()
        XCTAssertNil(tracker.activityState(for: 999))
    }

    func testRemoveSessionByPID() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.removeSession(pid: 100)
        XCTAssertNil(tracker.activityState(for: 100))
    }

    // MARK: - Aggregation

    func testAggregateStateNeedsInputWins() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "session_start", pid: 200))
        tracker.handleEvent(makeEvent(type: "permission_request", pid: 200))
        XCTAssertEqual(tracker.aggregateState(for: [100, 200]), .needsInput)
    }

    func testAggregateStateWorkingBeatsIdle() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "stop", pid: 100))
        tracker.handleEvent(makeEvent(type: "session_start", pid: 200))
        XCTAssertEqual(tracker.aggregateState(for: [100, 200]), .working)
    }

    func testAggregateStateEmptyPIDsReturnsNil() {
        let tracker = SessionActivityTracker()
        XCTAssertNil(tracker.aggregateState(for: []))
    }

    func testAggregateStateIgnoresUnknownPIDs() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        XCTAssertEqual(tracker.aggregateState(for: [100, 999]), .working)
    }

    // MARK: - Helpers

    private func makeEvent(type: String, pid: pid_t) -> HookEvent {
        HookEvent(eventType: type, pid: pid, sessionID: nil, cwd: nil, transcriptPath: nil, toolName: nil)
    }
}
