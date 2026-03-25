import XCTest
@testable import Tempest

final class MarkdownFileWatcherTests: XCTestCase {
    func testDetectsFileModification() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let filePath = tempDir.appendingPathComponent("test.md").path
        try "initial".write(toFile: filePath, atomically: false, encoding: .utf8)

        let expectation = expectation(description: "File modification detected")
        let watcher = MarkdownFileWatcher(path: filePath) { event in
            if case .modified = event { expectation.fulfill() }
        }
        watcher.start()

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            try? "modified".write(toFile: filePath, atomically: false, encoding: .utf8)
        }
        wait(for: [expectation], timeout: 3.0)
        watcher.stop()
    }

    func testStopPreventsCallbacks() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let filePath = tempDir.appendingPathComponent("test.md").path
        try "initial".write(toFile: filePath, atomically: false, encoding: .utf8)

        var callbackCount = 0
        let watcher = MarkdownFileWatcher(path: filePath) { _ in callbackCount += 1 }
        watcher.start()
        watcher.stop()

        try "modified".write(toFile: filePath, atomically: false, encoding: .utf8)
        let exp = expectation(description: "Wait")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { exp.fulfill() }
        wait(for: [exp], timeout: 2.0)
        XCTAssertEqual(callbackCount, 0)
    }
}
