import XCTest
@testable import Tempest

final class MarkdownHTMLBuilderTests: XCTestCase {
    func testBuildHTMLContainsMarkdownContent() {
        let markdown = "# Hello World\n\nThis is a test."
        let html = MarkdownHTMLBuilder.buildHTML(markdown: markdown)
        XCTAssertTrue(html.contains("<!DOCTYPE html>"))
        XCTAssertTrue(html.contains("Hello World"))
        XCTAssertTrue(html.contains("markdown-it"))
    }

    func testBuildHTMLContainsMermaidScript() {
        let markdown = "```mermaid\ngraph TD\n  A-->B\n```"
        let html = MarkdownHTMLBuilder.buildHTML(markdown: markdown)
        XCTAssertTrue(html.contains("mermaid"))
    }

    func testBuildHTMLEscapesBackticks() {
        let markdown = "Some `code` with backticks"
        let html = MarkdownHTMLBuilder.buildHTML(markdown: markdown)
        XCTAssertTrue(html.contains("\\`code\\`"))
    }

    func testBuildHTMLContainsBothColorSchemes() {
        let html = MarkdownHTMLBuilder.buildHTML(markdown: "test")
        XCTAssertTrue(html.contains("prefers-color-scheme: dark"))
        XCTAssertTrue(html.contains("prefers-color-scheme: light"))
    }
}
