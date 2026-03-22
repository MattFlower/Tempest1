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

        // Find jj by searching the inherited PATH directly.
        // Don't spawn a login shell — the UI test runner's sandbox
        // may not source .zprofile/.zshrc correctly.
        let jjPath = findBinary("jj")

        guard let jjPath else {
            throw XCTSkip("jj not available — skipping E2E tests")
        }

        let initProcess = Process()
        initProcess.executableURL = URL(fileURLWithPath: jjPath)
        initProcess.environment = ProcessInfo.processInfo.environment
        initProcess.arguments = ["git", "init"]
        initProcess.currentDirectoryPath = testRepoPath
        try initProcess.run()
        initProcess.waitUntilExit()
        guard initProcess.terminationStatus == 0 else {
            throw XCTSkip("jj git init failed — skipping E2E tests")
        }

        // Verify .jj directory was created
        let jjDir = testRepoPath + "/.jj"
        guard fm.fileExists(atPath: jjDir) else {
            throw XCTSkip("jj git init succeeded but .jj directory not found at \(jjDir)")
        }

        // Pre-create config.json so the onboarding sheet doesn't appear.
        let workspacesRoot = NSTemporaryDirectory() + "tempest-e2e-workspaces-\(runID)"
        try fm.createDirectory(atPath: workspacesRoot, withIntermediateDirectories: true, attributes: nil)

        let configJSON = """
        {
            "workspaceRoot": "\(workspacesRoot)",
            "claudeArgs": []
        }
        """
        try configJSON.write(toFile: testConfigDir + "/config.json", atomically: true, encoding: .utf8)

        // Pre-create repos.json so the test repo appears in the sidebar immediately.
        let reposJSON = "[\"\(testRepoPath!)\"]"
        try reposJSON.write(toFile: testConfigDir + "/repos.json", atomically: true, encoding: .utf8)

        app = XCUIApplication()
        app.launchEnvironment["TEMPEST_CONFIG_DIR"] = testConfigDir
        app.launchEnvironment["TEMPEST_TEST_REPO"] = testRepoPath
        app.launch()
    }

    override func tearDownWithError() throws {
        if app != nil {
            app.terminate()
            // Wait for the app to actually exit before the next test launches a new instance
            _ = app.wait(for: .notRunning, timeout: 10)
        }
        if testRepoPath != nil { try? FileManager.default.removeItem(atPath: testRepoPath) }
        if testConfigDir != nil { try? FileManager.default.removeItem(atPath: testConfigDir) }
    }

    // MARK: - Basic UI verification

    func testAppLaunchesWithEmptyState() throws {
        let placeholder = app.staticTexts["No Workspace Selected"].firstMatch
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5),
                      "Should show empty state when no workspace selected")
    }

    func testPreloadedRepoAppearsInSidebar() throws {
        let repoName = URL(fileURLWithPath: testRepoPath).lastPathComponent
        // Search broadly — section headers may not appear as staticTexts
        let repoLabel = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", repoName
        )).firstMatch
        XCTAssertTrue(repoLabel.waitForExistence(timeout: 10),
                      "Pre-loaded repo '\(repoName)' should appear in sidebar")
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
        let sheetDismissed = nameField.waitForNonExistence(timeout: 10)
        XCTAssertTrue(sheetDismissed, "Sheet should dismiss after creating workspace")

        // Workspace should appear in sidebar
        let workspaceRow = app.staticTexts["test-feature"].firstMatch
        XCTAssertTrue(workspaceRow.waitForExistence(timeout: 10),
                      "New workspace should appear in sidebar after creation")
    }

    func testNewWorkspaceSheetShowsNameField() throws {
        // Regression: clicking New Workspace must show the name field,
        // not an empty sheet.
        // Wait for repos to load (button becomes enabled)
        waitForReposToLoad()

        let newButton = app.buttons["new-workspace-button"].firstMatch
        XCTAssertTrue(newButton.waitForExistence(timeout: 5),
                      "New workspace button should exist")
        XCTAssertTrue(newButton.isEnabled,
                      "New workspace button should be enabled after repos load")
        // Force-click at the button's coordinate to handle safeAreaInset buttons
        newButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()

        let nameField = app.textFields["workspace-name-field"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5),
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

    // MARK: - Pane management

    func testShellButtonAppearsInToolbar() throws {
        createWorkspaceViaUI(name: "pane-test")

        let workspaceRow = app.staticTexts["pane-test"].firstMatch
        XCTAssertTrue(workspaceRow.waitForExistence(timeout: 10))
        workspaceRow.click()

        let shellButton = app.buttons["new-shell-button"].firstMatch
        XCTAssertTrue(shellButton.waitForExistence(timeout: 5),
                      "Shell button should be visible in workspace toolbar")
    }

    func testShellTabAndSplitPane() throws {
        createWorkspaceViaUI(name: "split-test")

        let workspaceRow = app.staticTexts["split-test"].firstMatch
        XCTAssertTrue(workspaceRow.waitForExistence(timeout: 10))
        workspaceRow.click()

        // Click Shell to create a shell tab
        let shellButton = app.buttons["new-shell-button"].firstMatch
        XCTAssertTrue(shellButton.waitForExistence(timeout: 5))
        shellButton.click()

        // Pane view should appear
        let paneView = app.descendants(matching: .any).matching(identifier: "pane-view").firstMatch
        XCTAssertTrue(paneView.waitForExistence(timeout: 5),
                      "Pane view should appear after creating a shell tab")

        // Split button should now be visible
        let splitButton = app.buttons["split-pane-button"].firstMatch
        XCTAssertTrue(splitButton.waitForExistence(timeout: 5),
                      "Split button should appear after a pane exists")
        splitButton.click()

        // Divider should appear between the two panes
        let divider = app.descendants(matching: .any).matching(identifier: "pane-divider").firstMatch
        XCTAssertTrue(divider.waitForExistence(timeout: 5),
                      "Divider should appear between panes after splitting")
    }

    // MARK: - Helpers

    /// Wait for the test repo to appear in the sidebar, indicating repos have loaded.
    private func waitForReposToLoad() {
        let repoName = URL(fileURLWithPath: testRepoPath).lastPathComponent
        let repoLabel = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", repoName
        )).firstMatch
        guard repoLabel.waitForExistence(timeout: 10) else {
            XCTFail("Repo '\(repoName)' did not appear in sidebar within 10 seconds")
            return
        }
    }

    private func createWorkspaceViaUI(name: String) {
        waitForReposToLoad()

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

        let sheetDismissed = nameField.waitForNonExistence(timeout: 10)
        XCTAssertTrue(sheetDismissed, "Sheet should dismiss after creating workspace")
    }

    /// Search for a binary by name — checks inherited PATH, then well-known
    /// Homebrew/system paths (UI test runner gets a sanitized environment).
    private func findBinary(_ name: String) -> String? {
        let fm = FileManager.default

        // Check inherited PATH first
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                let candidate = "\(dir)/\(name)"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }

        // Fallback: well-known paths (Homebrew Apple Silicon, Homebrew Intel, system)
        let fallbacks = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        for candidate in fallbacks {
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        return nil
    }
}
