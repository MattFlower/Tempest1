import XCTest
@testable import Tempest

final class HookEventListenerTests: XCTestCase {

    private var socketPath: String!

    override func setUp() {
        super.setUp()
        socketPath = NSTemporaryDirectory() + "test-tempest-\(UUID().uuidString).sock"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: socketPath)
        super.tearDown()
    }

    func testStartAndStop() throws {
        let listener = HookEventListener(socketPath: socketPath)
        try listener.start { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))
        listener.stop()
        // Cancel handler runs async on global queue — give it a moment
        let stopped = expectation(description: "socket cleaned up")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { [socketPath] in
            if !FileManager.default.fileExists(atPath: socketPath!) {
                stopped.fulfill()
            }
        }
        wait(for: [stopped], timeout: 2)
    }

    @MainActor
    func testReceivesEvent() throws {
        let listener = HookEventListener(socketPath: socketPath)
        let received = expectation(description: "event received")

        var receivedEvent: HookEvent?
        try listener.start { event in
            receivedEvent = event
            received.fulfill()
        }

        // Give the socket listener time to start accepting
        Thread.sleep(forTimeInterval: 0.1)

        sendToSocket("{\"event_type\":\"session_start\",\"pid\":12345}\n")

        wait(for: [received], timeout: 5)
        XCTAssertEqual(receivedEvent?.eventType, "session_start")
        XCTAssertEqual(receivedEvent?.pid, 12345)

        listener.stop()
    }

    @MainActor
    func testMalformedJSONIsDropped() throws {
        let listener = HookEventListener(socketPath: socketPath)
        let received = expectation(description: "valid event received")

        var eventCount = 0
        try listener.start { _ in
            eventCount += 1
            if eventCount == 1 {
                received.fulfill()
            }
        }

        Thread.sleep(forTimeInterval: 0.1)

        // Send garbage first — should be silently dropped
        sendToSocket("not json at all\n")
        Thread.sleep(forTimeInterval: 0.3)
        // Then send valid event
        sendToSocket("{\"event_type\":\"stop\",\"pid\":100}\n")

        wait(for: [received], timeout: 5)
        XCTAssertEqual(eventCount, 1)

        listener.stop()
    }

    func testCleansUpStaleSocketOnStart() throws {
        // Create a stale socket file
        FileManager.default.createFile(atPath: socketPath, contents: nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))

        let listener = HookEventListener(socketPath: socketPath)
        try listener.start { _ in }
        // Should have unlinked stale and created new socket
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))
        listener.stop()
    }

    // MARK: - Helpers

    private func sendToSocket(_ message: String) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            socketPath.withCString { cstr in
                _ = memcpy(ptr, cstr, min(socketPath.utf8.count, MemoryLayout.size(ofValue: ptr.pointee)))
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                _ = connect(fd, sockPtr, addrLen)
            }
        }

        _ = message.withCString { ptr in
            write(fd, ptr, message.utf8.count)
        }
    }
}
