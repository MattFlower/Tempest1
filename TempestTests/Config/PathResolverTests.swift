import XCTest
@testable import Tempest

final class PathResolverTests: XCTestCase {

    func testResolveFromPATH() throws {
        let resolver = PathResolver()
        let path = try resolver.resolve(binary: "ls", configuredPath: nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    func testResolveWithExplicitPath() throws {
        let resolver = PathResolver()
        let path = try resolver.resolve(binary: "ls", configuredPath: "/bin/ls")
        XCTAssertEqual(path, "/bin/ls")
    }

    func testResolveUnknownBinaryThrows() {
        let resolver = PathResolver()
        XCTAssertThrowsError(
            try resolver.resolve(binary: "nonexistent-binary-xyz", configuredPath: nil)
        )
    }
}
