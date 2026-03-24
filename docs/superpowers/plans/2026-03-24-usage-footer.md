# Usage Footer Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a footer bar to each workspace showing daily API usage (input, output, cache read tokens + cost) for both global totals and the current project.

**Architecture:** A shared `UsageService` (@Observable) shells out to `npx ccusage@latest` every 5 minutes in a background task, parses JSON, and exposes daily totals + per-project breakdowns. A `UsageFooterView` reads from this service via the SwiftUI environment and renders two grouped pills (TODAY / PROJECT) at the bottom of each `WorkspaceDetailView`.

**Tech Stack:** Swift 6.0, SwiftUI, Foundation Process API, XCTest

**Spec:** `docs/superpowers/specs/2026-03-24-usage-footer-design.md`

---

### File Structure

| Action | Path | Responsibility |
|--------|------|----------------|
| Create | `Tempest/Models/UsageData.swift` | UsageData struct + slug helper + token formatting |
| Create | `Tempest/Models/UsageService.swift` | UsageService @Observable class with timer + process |
| Create | `Tempest/Views/UsageFooterView.swift` | Footer view with pill layout |
| Create | `TempestTests/Models/UsageDataTests.swift` | Tests for UsageData, slug conversion, formatting |
| Create | `TempestTests/Models/UsageServiceTests.swift` | Tests for JSON parsing logic |
| Modify | `Tempest/TempestApp.swift` | Instantiate UsageService, inject via environment |
| Modify | `Tempest/Views/WorkspaceDetailView.swift` | Add UsageFooterView to VStack |

---

### Task 1: UsageData Model + Helpers

**Files:**
- Create: `Tempest/Models/UsageData.swift`
- Create: `TempestTests/Models/UsageDataTests.swift`

- [ ] **Step 1: Write failing tests for UsageData and helpers**

Create `TempestTests/Models/UsageDataTests.swift`:

```swift
import XCTest
@testable import Tempest

final class UsageDataTests: XCTestCase {

    // MARK: - Slug Conversion

    func testPathToSlug() {
        let path = "/Users/mflower/tempest/workspaces/code-Tempest/footer"
        XCTAssertEqual(UsageData.projectSlug(from: path), "-Users-mflower-tempest-workspaces-code-Tempest-footer")
    }

    func testPathToSlugTrailingSlash() {
        let path = "/Users/mflower/code/"
        XCTAssertEqual(UsageData.projectSlug(from: path), "-Users-mflower-code-")
    }

    // MARK: - Token Formatting

    func testFormatTokensSmall() {
        XCTAssertEqual(UsageData.formatTokens(288), "288")
    }

    func testFormatTokensThousands() {
        XCTAssertEqual(UsageData.formatTokens(4_448), "4.4K")
    }

    func testFormatTokensMillions() {
        XCTAssertEqual(UsageData.formatTokens(12_684_109), "12.7M")
    }

    func testFormatTokensZero() {
        XCTAssertEqual(UsageData.formatTokens(0), "0")
    }

    func testFormatTokensExactThousand() {
        XCTAssertEqual(UsageData.formatTokens(1_000), "1.0K")
    }

    func testFormatTokensExactMillion() {
        XCTAssertEqual(UsageData.formatTokens(1_000_000), "1.0M")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -only-testing TempestTests/UsageDataTests 2>&1 | tail -20`
Expected: Compilation error — `UsageData` not defined.

- [ ] **Step 3: Implement UsageData**

Create `Tempest/Models/UsageData.swift`:

```swift
import Foundation

struct UsageData: Sendable, Equatable {
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let totalCost: Double

    /// Convert a workspace file path to the slug format ccusage uses as project keys.
    /// e.g. "/Users/me/code/project" → "-Users-me-code-project"
    static func projectSlug(from path: String) -> String {
        path.replacingOccurrences(of: "/", with: "-")
    }

    /// Format a token count for compact display: 288, 4.4K, 12.7M
    static func formatTokens(_ count: Int) -> String {
        switch count {
        case 1_000_000...:
            return String(format: "%.1fM", Double(count) / 1_000_000)
        case 1_000...:
            return String(format: "%.1fK", Double(count) / 1_000)
        default:
            return "\(count)"
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -only-testing TempestTests/UsageDataTests 2>&1 | tail -20`
Expected: All 6 tests PASS.

- [ ] **Step 5: Commit**

```bash
jj new -m "feat: add UsageData model with slug conversion and token formatting"
```

---

### Task 2: UsageService

**Files:**
- Create: `Tempest/Models/UsageService.swift`
- Create: `TempestTests/Models/UsageServiceTests.swift`

- [ ] **Step 1: Write failing tests for JSON parsing**

Create `TempestTests/Models/UsageServiceTests.swift`:

```swift
import XCTest
@testable import Tempest

final class UsageServiceTests: XCTestCase {

    func testParseDailyTotals() throws {
        let json = """
        {
          "daily": [],
          "totals": {
            "inputTokens": 288,
            "outputTokens": 20305,
            "cacheCreationTokens": 630463,
            "cacheReadTokens": 12684109,
            "totalCost": 8.853842849999994,
            "totalTokens": 13335165
          }
        }
        """.data(using: .utf8)!

        let result = try UsageService.parseResponse(json)
        XCTAssertEqual(result.dailyTotals?.inputTokens, 288)
        XCTAssertEqual(result.dailyTotals?.outputTokens, 20305)
        XCTAssertEqual(result.dailyTotals?.cacheReadTokens, 12684109)
        XCTAssertEqual(result.dailyTotals?.totalCost, 8.853842849999994, accuracy: 0.001)
        XCTAssertTrue(result.projectBreakdowns.isEmpty)
    }

    func testParseWithInstances() throws {
        let json = """
        {
          "projects": {
            "-Users-me-code-project": [
              {
                "date": "2026-03-24",
                "inputTokens": 139,
                "outputTokens": 4448,
                "cacheCreationTokens": 149813,
                "cacheReadTokens": 1734468,
                "totalTokens": 1888868,
                "totalCost": 0.86118965
              }
            ],
            "-Users-me-code-other": [
              {
                "date": "2026-03-24",
                "inputTokens": 90,
                "outputTokens": 15071,
                "cacheCreationTokens": 362144,
                "cacheReadTokens": 13084314,
                "totalTokens": 13461619,
                "totalCost": 9.182993
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let result = try UsageService.parseResponse(json)
        // When --instances is used, totals key is absent; dailyTotals should be sum
        XCTAssertNil(result.dailyTotals)
        XCTAssertEqual(result.projectBreakdowns.count, 2)

        let project = try XCTUnwrap(result.projectBreakdowns["-Users-me-code-project"])
        XCTAssertEqual(project.inputTokens, 139)
        XCTAssertEqual(project.outputTokens, 4448)
        XCTAssertEqual(project.cacheReadTokens, 1734468)
        XCTAssertEqual(project.totalCost, 0.86118965, accuracy: 0.001)
    }

    func testParseEmptyResponse() throws {
        let json = "[]".data(using: .utf8)!
        XCTAssertThrowsError(try UsageService.parseResponse(json))
    }

    func testParseDailyWithInstances() throws {
        // The actual command returns both daily+totals AND projects
        let json = """
        {
          "projects": {
            "-Users-me-code-a": [
              {
                "date": "2026-03-24",
                "inputTokens": 100,
                "outputTokens": 200,
                "cacheCreationTokens": 300,
                "cacheReadTokens": 400,
                "totalTokens": 1000,
                "totalCost": 1.50
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let result = try UsageService.parseResponse(json)
        XCTAssertEqual(result.projectBreakdowns.count, 1)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -only-testing TempestTests/UsageServiceTests 2>&1 | tail -20`
Expected: Compilation error — `UsageService` not defined.

- [ ] **Step 3: Implement UsageService**

Create `Tempest/Models/UsageService.swift`:

```swift
import Foundation
import SwiftUI

// MARK: - Environment Key

private struct UsageServiceKey: EnvironmentKey {
    static let defaultValue: UsageService? = nil
}

extension EnvironmentValues {
    var usageService: UsageService? {
        get { self[UsageServiceKey.self] }
        set { self[UsageServiceKey.self] = newValue }
    }
}

// MARK: - Parsed Response

struct UsageParseResult: Sendable {
    let dailyTotals: UsageData?
    let projectBreakdowns: [String: UsageData]
}

// MARK: - Service

@Observable
@MainActor
final class UsageService {
    var dailyTotals: UsageData?
    var projectBreakdowns: [String: UsageData] = [:]
    var lastUpdated: Date?
    var isStale: Bool = false

    private var timer: Timer?
    private static let interval: TimeInterval = 300 // 5 minutes

    init() {
        fetch()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.fetch()
            }
        }
        timer?.tolerance = 30 // energy efficiency
    }

    deinit {
        timer?.invalidate()
    }

    func fetch() {
        Task.detached { [weak self] in
            do {
                let data = try await Self.runCCUsage()
                let result = try Self.parseResponse(data)
                await MainActor.run {
                    guard let self else { return }
                    // Compute daily totals by summing all project breakdowns
                    if !result.projectBreakdowns.isEmpty {
                        var totalIn = 0, totalOut = 0, totalCache = 0
                        var totalCost = 0.0
                        for (_, usage) in result.projectBreakdowns {
                            totalIn += usage.inputTokens
                            totalOut += usage.outputTokens
                            totalCache += usage.cacheReadTokens
                            totalCost += usage.totalCost
                        }
                        self.dailyTotals = UsageData(
                            inputTokens: totalIn,
                            outputTokens: totalOut,
                            cacheReadTokens: totalCache,
                            totalCost: totalCost
                        )
                    } else if let totals = result.dailyTotals {
                        self.dailyTotals = totals
                    }
                    self.projectBreakdowns = result.projectBreakdowns
                    self.lastUpdated = Date()
                    self.isStale = false
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isStale = true
                }
            }
        }
    }

    // MARK: - Process Execution

    private static func runCCUsage() async throws -> Data {
        let today = Self.todayString()
        let command = "npx ccusage@latest daily --json --since \(today) --instances"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", command]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe() // discard stderr

        try process.run()

        // Timeout after 10 seconds
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning && Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000) // 100ms
        }
        if process.isRunning {
            process.terminate()
            throw UsageServiceError.timeout
        }

        return pipe.fileHandleForReading.readDataToEndOfFile()
    }

    static func todayString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: Date())
    }

    // MARK: - JSON Parsing

    static func parseResponse(_ data: Data) throws -> UsageParseResult {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UsageServiceError.invalidJSON
        }

        // Parse totals (from non-instances response)
        var dailyTotals: UsageData? = nil
        if let totals = json["totals"] as? [String: Any] {
            dailyTotals = parseUsageDict(totals)
        }

        // Parse per-project breakdowns (from --instances response)
        var projectBreakdowns: [String: UsageData] = [:]
        if let projects = json["projects"] as? [String: Any] {
            for (slug, value) in projects {
                guard let entries = value as? [[String: Any]],
                      let first = entries.first else { continue }
                if let usage = parseUsageDict(first) {
                    projectBreakdowns[slug] = usage
                }
            }
        }

        return UsageParseResult(
            dailyTotals: dailyTotals,
            projectBreakdowns: projectBreakdowns
        )
    }

    private static func parseUsageDict(_ dict: [String: Any]) -> UsageData? {
        guard let input = dict["inputTokens"] as? Int,
              let output = dict["outputTokens"] as? Int,
              let cacheRead = dict["cacheReadTokens"] as? Int,
              let cost = dict["totalCost"] as? Double else {
            return nil
        }
        return UsageData(
            inputTokens: input,
            outputTokens: output,
            cacheReadTokens: cacheRead,
            totalCost: cost
        )
    }
}

enum UsageServiceError: Error {
    case timeout
    case invalidJSON
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -only-testing TempestTests/UsageServiceTests 2>&1 | tail -20`
Expected: All 4 tests PASS.

- [ ] **Step 5: Commit**

```bash
jj new -m "feat: add UsageService with ccusage polling and JSON parsing"
```

---

### Task 3: UsageFooterView

**Files:**
- Create: `Tempest/Views/UsageFooterView.swift`

- [ ] **Step 1: Create UsageFooterView**

Create `Tempest/Views/UsageFooterView.swift`:

```swift
import SwiftUI

struct UsageFooterView: View {
    let workspacePath: String
    @Environment(\.usageService) private var usageService

    private var projectSlug: String {
        UsageData.projectSlug(from: workspacePath)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let service = usageService {
                if let daily = service.dailyTotals {
                    UsagePill(label: "TODAY", data: daily, costColor: .green)
                }

                if let project = service.projectBreakdowns[projectSlug] {
                    UsagePill(label: "PROJECT", data: project, costColor: Color(.systemGreen))
                }

                Spacer()

                if let lastUpdated = service.lastUpdated {
                    HStack(spacing: 4) {
                        if service.isStale {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                                .font(.system(size: 9))
                        }
                        Text(relativeTime(from: lastUpdated))
                            .foregroundStyle(.white.opacity(0.25))
                    }
                    .font(.system(size: 10))
                } else {
                    Text("Loading...")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.25))
                }
            } else {
                Text("Usage unavailable")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.25))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private func relativeTime(from date: Date) -> String {
        let seconds = Int(-date.timeIntervalSinceNow)
        switch seconds {
        case ..<60:
            return "Updated just now"
        case 60..<3600:
            let minutes = seconds / 60
            return "Updated \(minutes)m ago"
        default:
            let hours = seconds / 3600
            return "Updated \(hours)h ago"
        }
    }
}

// MARK: - Usage Pill

private struct UsagePill: View {
    let label: String
    let data: UsageData
    let costColor: Color

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))

            HStack(spacing: 4) {
                Text("↓\(UsageData.formatTokens(data.inputTokens))")
                Text("↑\(UsageData.formatTokens(data.outputTokens))")
                Text("⟳\(UsageData.formatTokens(data.cacheReadTokens))")
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.7))

            Text(String(format: "$%.2f", data.totalCost))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(costColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest 2>&1 | tail -10`
Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit**

```bash
jj new -m "feat: add UsageFooterView with grouped pill layout"
```

---

### Task 4: Integration

**Files:**
- Modify: `Tempest/TempestApp.swift:69-88` — add UsageService @State and .environment()
- Modify: `Tempest/Views/WorkspaceDetailView.swift:28-82` — add UsageFooterView to VStack

- [ ] **Step 1: Add UsageService to TempestApp**

In `Tempest/TempestApp.swift`, add a `@State` property alongside the other state:

```swift
@State private var usageService = UsageService()
```

Add after line 69 (after `@State private var manager = WorkspaceManager()`).

Then in the body, chain `.environment(\.usageService, usageService)` on the ContentView, alongside the existing `.environment(\.historyStore, historyStore)`:

```swift
ContentView(manager: manager, activityTracker: activityTracker)
    .environment(\.historyStore, historyStore)
    .environment(\.usageService, usageService)
```

- [ ] **Step 2: Add UsageFooterView to WorkspaceDetailView**

In `Tempest/Views/WorkspaceDetailView.swift`, add `UsageFooterView` as the last item in the VStack, right before the closing `}` of the VStack (before the `.onAppear` modifier). It should appear after both the `if let node = rootNode` block and the `else` block:

```swift
            // ... existing PaneTreeView / ContentUnavailableView blocks ...

            UsageFooterView(workspacePath: workspace.path.path)
        }
        .onAppear {
```

- [ ] **Step 3: Build and verify**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest 2>&1 | tail -10`
Expected: BUILD SUCCEEDED.

- [ ] **Step 4: Run all tests**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 5: Commit**

```bash
jj new -m "feat: integrate usage footer into workspace view"
```

---

### Task 5: Manual Verification

- [ ] **Step 1: Build and run the app**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -configuration Debug 2>&1 | tail -10`
Then launch the app to visually verify:
- Footer appears at the bottom of each workspace
- TODAY pill shows global daily totals
- PROJECT pill shows per-workspace data (may be empty for new workspaces)
- "Updated just now" timestamp appears on the right
- Footer uses .bar background matching the toolbar
- Pills have subtle background and rounded corners

- [ ] **Step 2: Verify stale state**

Temporarily disconnect from internet or rename `npx` to verify:
- After next poll fails, the stale warning indicator (yellow triangle) appears
- Previous data is preserved in the pills

- [ ] **Step 3: Final commit if any adjustments needed**

```bash
jj new -m "fix: adjust footer styling after visual verification"
```
