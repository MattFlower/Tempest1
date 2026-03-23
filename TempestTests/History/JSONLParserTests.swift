import XCTest
@testable import Tempest

final class JSONLParserTests: XCTestCase {

    func testParseUserMessage() throws {
        let line = """
        {"type":"user","message":{"role":"user","content":"Fix the auth bug"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        """
        let result = try JSONLParser.parseLine(line)
        guard case .message(let msg) = result else {
            XCTFail("Expected .message"); return
        }
        XCTAssertEqual(msg.type, "user")
        XCTAssertEqual(msg.textContent, "Fix the auth bug")
        XCTAssertEqual(msg.searchableText, "Fix the auth bug")
        XCTAssertTrue(msg.toolCalls.isEmpty)
    }

    func testParseAssistantWithToolCalls() throws {
        let line = """
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Looking at it."},{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"src/auth.ts"}},{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"git status","description":"Check status"}}]},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"sess-1"}
        """
        let result = try JSONLParser.parseLine(line)
        guard case .message(let msg) = result else {
            XCTFail("Expected .message"); return
        }
        XCTAssertEqual(msg.type, "assistant")
        XCTAssertEqual(msg.textContent, "Looking at it.")
        XCTAssertEqual(msg.toolCalls.count, 2)
        XCTAssertEqual(msg.toolCalls[0].name, "Read")
        XCTAssertEqual(msg.toolCalls[0].inputSummary, "src/auth.ts")
        XCTAssertEqual(msg.toolCalls[1].name, "Bash")
        XCTAssertEqual(msg.toolCalls[1].inputSummary, "git status")
        XCTAssertTrue(msg.searchableText!.contains("Read"))
        XCTAssertTrue(msg.searchableText!.contains("src/auth.ts"))
    }

    func testSkipsNoiseTypes() throws {
        let queueOp = """
        {"type":"queue-operation","operation":"enqueue","timestamp":"2026-03-22T10:00:02Z","sessionId":"sess-1"}
        """
        let result = try JSONLParser.parseLine(queueOp)
        guard case .skipped = result else {
            XCTFail("Expected .skipped for queue-operation"); return
        }

        let progress = """
        {"type":"progress","data":{},"timestamp":"2026-03-22T10:00:04Z"}
        """
        let result2 = try JSONLParser.parseLine(progress)
        guard case .skipped = result2 else {
            XCTFail("Expected .skipped for progress"); return
        }
    }

    func testMalformedLineReturnsSkipped() {
        let result = try? JSONLParser.parseLine("not json at all {{{")
        XCTAssertNil(result, "Should throw on malformed JSON")
    }

    func testToolSummaryExtraction() {
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "Bash", input: ["command": "git log", "description": "test"]), "git log")
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "Read", input: ["file_path": "/src/main.swift"]), "/src/main.swift")
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "Grep", input: ["pattern": "TODO", "path": "."]), "TODO")
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "Edit", input: ["file_path": "/src/main.swift", "old_string": "foo", "new_string": "bar"]), "/src/main.swift")
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "UnknownTool", input: ["key": "value"]), "UnknownTool key")
    }

    func testParseSessionFile() throws {
        // Use the fixture file - construct path relative to source file
        let sourceFile = URL(fileURLWithPath: #filePath)
        let fixtureURL = sourceFile.deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent("sample-session.jsonl")

        let messages = try JSONLParser.parseFile(at: fixtureURL, fromOffset: 0)
        // 6 lines total: user, assistant, queue-op (skip), system, progress (skip), file-history (skip)
        XCTAssertEqual(messages.parsed.count, 3, "Should have user + assistant + system")
        XCTAssertEqual(messages.parsed[0].type, "user")
        XCTAssertEqual(messages.parsed[1].type, "assistant")
        XCTAssertEqual(messages.parsed[2].type, "system")
        XCTAssertGreaterThan(messages.endOffset, 0)
    }
}
