import CryptoKit
import XCTest
@testable import Tempest

@MainActor
final class BookmarkManagerTests: XCTestCase {

    private var originalConfigDir: URL!
    private var tempDirs: [URL] = []

    override func setUp() {
        super.setUp()
        originalConfigDir = AppConfig.configDirURL
    }

    override func tearDown() {
        AppConfig.configDirURL = originalConfigDir
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    // MARK: - URL Normalization

    func testNormalizeURLLowercasesSchemeAndHost() {
        XCTAssertEqual(
            normalizeBookmarkURL("HTTPS://GitHub.COM/org/repo"),
            "https://github.com/org/repo"
        )
    }

    func testNormalizeURLStripsTrailingSlash() {
        XCTAssertEqual(
            normalizeBookmarkURL("https://example.com/path/"),
            "https://example.com/path"
        )
    }

    func testNormalizeURLPreservesQueryAndFragment() {
        XCTAssertEqual(
            normalizeBookmarkURL("https://example.com/search?q=test#section"),
            "https://example.com/search?q=test#section"
        )
    }

    func testNormalizeURLRootPathKeptAsIs() {
        XCTAssertEqual(
            normalizeBookmarkURL("https://example.com/"),
            "https://example.com/"
        )
    }

    func testNormalizeURLInvalidStringReturnsOriginal() {
        let invalid = "http://[::1"
        XCTAssertEqual(normalizeBookmarkURL(invalid), invalid)
    }

    // MARK: - Helper

    /// Creates a BookmarkManager backed by a temporary directory so tests
    /// don't pollute the real config.
    private func makeTempManager() -> BookmarkManager {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        tempDirs.append(tempDir)
        AppConfig.configDirURL = tempDir
        let repoPath = URL(fileURLWithPath: "/tmp/test-repo-\(UUID().uuidString)")
        return BookmarkManager(repoPath: repoPath)
    }

    // MARK: - CRUD

    func testAddBookmark() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Example")
        XCTAssertEqual(manager.bookmarks.count, 1)
        XCTAssertEqual(manager.bookmarks[0].label, "Example")
        XCTAssertEqual(manager.bookmarks[0].url, "https://example.com")
    }

    func testAddDuplicateURLIsIgnored() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "First")
        manager.add(url: "https://example.com", label: "Second")
        XCTAssertEqual(manager.bookmarks.count, 1)
        XCTAssertEqual(manager.bookmarks[0].label, "First")
    }

    func testAddNormalizesURL() {
        let manager = makeTempManager()
        manager.add(url: "HTTPS://Example.COM/path/", label: "Test")
        XCTAssertEqual(manager.bookmarks[0].url, "https://example.com/path")
    }

    func testRemoveBookmark() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Example")
        let id = manager.bookmarks[0].id
        manager.remove(id: id)
        XCTAssertTrue(manager.bookmarks.isEmpty)
    }

    func testUpdateLabel() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Old")
        let id = manager.bookmarks[0].id
        manager.update(id: id, label: "New")
        XCTAssertEqual(manager.bookmarks[0].label, "New")
    }

    func testContainsURL() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Example")
        XCTAssertTrue(manager.contains(url: "https://example.com"))
        XCTAssertTrue(manager.contains(url: "HTTPS://EXAMPLE.COM"))
        XCTAssertFalse(manager.contains(url: "https://other.com"))
    }

    func testBookmarkForURL() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Example")
        XCTAssertNotNil(manager.bookmark(for: "https://example.com"))
        XCTAssertNil(manager.bookmark(for: "https://other.com"))
    }

    func testMoveBookmark() {
        let manager = makeTempManager()
        manager.add(url: "https://a.com", label: "A")
        manager.add(url: "https://b.com", label: "B")
        manager.add(url: "https://c.com", label: "C")
        manager.move(fromIndex: 2, toIndex: 0)
        XCTAssertEqual(manager.bookmarks.map(\.label), ["C", "A", "B"])
        XCTAssertEqual(manager.bookmarks.map(\.position), [0, 1, 2])
    }

    func testPositionAutoIncrements() {
        let manager = makeTempManager()
        manager.add(url: "https://a.com", label: "A")
        manager.add(url: "https://b.com", label: "B")
        XCTAssertEqual(manager.bookmarks[0].position, 0)
        XCTAssertEqual(manager.bookmarks[1].position, 1)
    }

    // MARK: - Persistence

    func testPersistenceRoundTrip() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        tempDirs.append(tempDir)
        AppConfig.configDirURL = tempDir
        let repoPath = URL(fileURLWithPath: "/tmp/test-repo-persistence")

        let manager1 = BookmarkManager(repoPath: repoPath)
        manager1.add(url: "https://example.com", label: "Saved")

        // Create a second manager for same repo — should load from disk
        let manager2 = BookmarkManager(repoPath: repoPath)
        XCTAssertEqual(manager2.bookmarks.count, 1)
        XCTAssertEqual(manager2.bookmarks[0].label, "Saved")
        XCTAssertEqual(manager2.bookmarks[0].url, "https://example.com")
    }

    func testCorruptFileStartsEmpty() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        tempDirs.append(tempDir)
        AppConfig.configDirURL = tempDir

        // Write garbage to the bookmarks file
        let repoPath = URL(fileURLWithPath: "/tmp/test-repo-corrupt")
        let canonical = repoPath.standardizedFileURL.path
        let hash = SHA256.hash(data: Data(canonical.utf8))
        let hashString = hash.compactMap { String(format: "%02x", $0) }.joined()
        let bookmarksDir = tempDir.appendingPathComponent("bookmarks")
        try? FileManager.default.createDirectory(at: bookmarksDir, withIntermediateDirectories: true)
        let filePath = bookmarksDir.appendingPathComponent("\(hashString).json")
        try? "not json".data(using: .utf8)!.write(to: filePath)

        let manager = BookmarkManager(repoPath: repoPath)
        XCTAssertTrue(manager.bookmarks.isEmpty)
    }

    func testMissingFileStartsEmpty() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        tempDirs.append(tempDir)
        AppConfig.configDirURL = tempDir
        let repoPath = URL(fileURLWithPath: "/tmp/test-repo-missing-\(UUID().uuidString)")
        let manager = BookmarkManager(repoPath: repoPath)
        XCTAssertTrue(manager.bookmarks.isEmpty)
    }
}
