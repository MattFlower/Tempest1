import XCTest
@testable import Tempest

final class VCSDetectorTests: XCTestCase {

    let testDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vcs-test-\(UUID().uuidString)")

    override func setUp() {
        try? FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: testDir)
    }

    func testDetectsJJ() throws {
        try FileManager.default.createDirectory(
            at: testDir.appendingPathComponent(".jj"),
            withIntermediateDirectories: true
        )
        let provider = try VCSDetector.detect(for: testDir)
        XCTAssertTrue(provider is JJProvider)
    }

    func testDetectsGit() throws {
        try FileManager.default.createDirectory(
            at: testDir.appendingPathComponent(".git"),
            withIntermediateDirectories: true
        )
        let provider = try VCSDetector.detect(for: testDir)
        XCTAssertTrue(provider is GitProvider)
    }

    func testDetectsNothing() {
        XCTAssertThrowsError(try VCSDetector.detect(for: testDir)) { error in
            XCTAssertTrue(error is TempestError)
        }
    }

    func testJJPreferredOverGit() throws {
        try FileManager.default.createDirectory(
            at: testDir.appendingPathComponent(".jj"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: testDir.appendingPathComponent(".git"),
            withIntermediateDirectories: true
        )
        let provider = try VCSDetector.detect(for: testDir)
        XCTAssertTrue(provider is JJProvider)
    }
}
