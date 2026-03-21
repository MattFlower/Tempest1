import XCTest

final class TempestUITests: XCTestCase {

    var app: XCUIApplication!
    var testRepoPath: String!
    var testConfigDir: String!

    override func setUpWithError() throws {
        continueAfterFailure = false

        let runID = UUID().uuidString.prefix(8)
        testRepoPath = NSTemporaryDirectory() + "tempest-e2e-repo-\(runID)"
        testConfigDir = NSTemporaryDirectory() + "tempest-e2e-config-\(runID)"

        let fm = FileManager.default
        try fm.createDirectory(atPath: testRepoPath, withIntermediateDirectories: true, attributes: nil)
        try fm.createDirectory(atPath: testConfigDir, withIntermediateDirectories: true, attributes: nil)

        // Find jj via login shell PATH (GUI apps don't inherit PATH)
        let pathProcess = Process()
        pathProcess.executableURL = URL(fileURLWithPath: "/bin/zsh")
        pathProcess.arguments = ["-l", "-c", "which jj"]
        let pathPipe = Pipe()
        pathProcess.standardOutput = pathPipe
        try pathProcess.run()
        pathProcess.waitUntilExit()
        let jjPath = String(data: pathPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !jjPath.isEmpty else {
            throw XCTSkip("jj not available — skipping E2E tests")
        }

        let initProcess = Process()
        initProcess.executableURL = URL(fileURLWithPath: jjPath)
        initProcess.arguments = ["git", "init"]
        initProcess.currentDirectoryPath = testRepoPath
        try initProcess.run()
        initProcess.waitUntilExit()
        guard initProcess.terminationStatus == 0 else {
            throw XCTSkip("jj git init failed — skipping E2E tests")
        }

        app = XCUIApplication()
        app.launchEnvironment["TEMPEST_CONFIG_DIR"] = testConfigDir
        app.launchEnvironment["TEMPEST_TEST_REPO"] = testRepoPath
        app.launch()
    }

    override func tearDownWithError() throws {
        app.terminate()
        try? FileManager.default.removeItem(atPath: testRepoPath)
        try? FileManager.default.removeItem(atPath: testConfigDir)
    }

    // MARK: - Basic UI verification

    func testAppLaunchesWithEmptyState() throws {
        let placeholder = app.staticTexts["No Workspace Selected"].firstMatch
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5),
                      "Should show empty state when no workspace selected")
    }

    func testPreloadedRepoAppearsInSidebar() throws {
        let repoName = URL(fileURLWithPath: testRepoPath).lastPathComponent
        let repoLabel = app.staticTexts[repoName].firstMatch
        XCTAssertTrue(repoLabel.waitForExistence(timeout: 5),
                      "Pre-loaded repo should appear in sidebar")
    }

    // MARK: - Create workspace flow

    func testCreateWorkspaceFlow() throws {
        let newButton = app.buttons["new-workspace-button"].firstMatch
        XCTAssertTrue(newButton.waitForExistence(timeout: 5))
        newButton.click()

        let nameField = app.textFields["workspace-name-field"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5),
                      "New workspace sheet should appear with name field")

        nameField.click()
        nameField.typeText("test-feature")

        let createButton = app.buttons["create-workspace-button"].firstMatch
        XCTAssertTrue(createButton.isEnabled,
                      "Create button should be enabled after entering a name")
        createButton.click()

        // Sheet should dismiss (no error shown)
        let dismissed = NSPredicate(format: "exists == false")
        expectation(for: dismissed, evaluatedWith: nameField, handler: nil)
        waitForExpectations(timeout: 10, handler: nil)

        // Workspace should appear in sidebar
        let workspaceRow = app.staticTexts["test-feature"].firstMatch
        XCTAssertTrue(workspaceRow.waitForExistence(timeout: 10),
                      "New workspace should appear in sidebar after creation")
    }

    func testNewWorkspaceSheetShowsNameField() throws {
        // Regression: clicking New Workspace must show the name field,
        // not an empty sheet.
        let newButton = app.buttons["new-workspace-button"].firstMatch
        XCTAssertTrue(newButton.waitForExistence(timeout: 5))
        newButton.click()

        let nameField = app.textFields["workspace-name-field"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 3),
                      "New workspace sheet must contain the name field, not be empty")

        let createButton = app.buttons["create-workspace-button"].firstMatch
        XCTAssertTrue(createButton.waitForExistence(timeout: 3),
                      "New workspace sheet must contain the Create button")

        // Dismiss
        app.typeKey(.escape, modifierFlags: [])
    }

    // MARK: - Workspace selection

    func testSelectWorkspaceShowsDetailView() throws {
        createWorkspaceViaUI(name: "select-test")

        let workspaceRow = app.staticTexts["select-test"].firstMatch
        XCTAssertTrue(workspaceRow.waitForExistence(timeout: 10))
        workspaceRow.click()

        let title = app.staticTexts["workspace-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5),
                      "Workspace title should appear in detail view")

        let newSessionButton = app.buttons["new-session-button"].firstMatch
        XCTAssertTrue(newSessionButton.waitForExistence(timeout: 5),
                      "New Session button should be visible")

        let resumeButton = app.buttons["resume-session-button"].firstMatch
        XCTAssertTrue(resumeButton.exists,
                      "Resume button should be visible")
    }

    // MARK: - Helpers

    private func createWorkspaceViaUI(name: String) {
        let newButton = app.buttons["new-workspace-button"].firstMatch
        guard newButton.waitForExistence(timeout: 5) else {
            XCTFail("New workspace button not found")
            return
        }
        newButton.click()

        let nameField = app.textFields["workspace-name-field"].firstMatch
        guard nameField.waitForExistence(timeout: 5) else {
            XCTFail("Name field not found in new workspace sheet")
            return
        }
        nameField.click()
        nameField.typeText(name)

        let createButton = app.buttons["create-workspace-button"].firstMatch
        guard createButton.waitForExistence(timeout: 5), createButton.isEnabled else {
            XCTFail("Create button not found or not enabled")
            return
        }
        createButton.click()

        let dismissed = NSPredicate(format: "exists == false")
        let exp = expectation(for: dismissed, evaluatedWith: nameField, handler: nil)
        wait(for: [exp], timeout: 10)
    }
}
