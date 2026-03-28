import XCTest
@testable import Tempest

final class PRSocketServerTests: XCTestCase {
    func testParseHTTPRequestLine() {
        let raw = "GET /workspace/my-ws/events HTTP/1.1\r\nHost: localhost\r\n\r\n"
        let parsed = HTTPRequest.parse(Data(raw.utf8))
        XCTAssertEqual(parsed?.method, "GET")
        XCTAssertEqual(parsed?.path, "/workspace/my-ws/events")
    }

    func testParseHTTPPostWithBody() {
        let body = #"{"node_id":"N1","reply_text":"ok","has_code_change":false}"#
        let raw = "POST /workspace/my-ws/draft HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        let parsed = HTTPRequest.parse(Data(raw.utf8))
        XCTAssertEqual(parsed?.method, "POST")
        XCTAssertEqual(parsed?.path, "/workspace/my-ws/draft")
        XCTAssertEqual(parsed?.body, body)
    }

    func testExtractWorkspaceName() {
        XCTAssertEqual(PRSocketServer.extractWorkspace(from: "/workspace/auth-refactor/events"), "auth-refactor")
        XCTAssertEqual(PRSocketServer.extractWorkspace(from: "/workspace/my-ws/draft"), "my-ws")
        XCTAssertNil(PRSocketServer.extractWorkspace(from: "/other/path"))
    }

    func testSSEEventFormatting() {
        let json = #"{"node_id":"N1","author":"rev","body":"fix this"}"#
        let sse = PRSocketServer.formatSSE(event: "review_comment", data: json)
        XCTAssertEqual(sse, "event: review_comment\ndata: \(json)\n\n")
    }

    func testHTTPResponseFormatting() {
        let response = HTTPResponse.ok(body: "accepted")
        let raw = response.serialize()
        XCTAssertTrue(raw.contains("HTTP/1.1 200 OK"))
        XCTAssertTrue(raw.contains("accepted"))
    }
}
