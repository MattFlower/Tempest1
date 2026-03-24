# Usage Footer Design

## Summary

Add a footer bar to the bottom of each workspace in Tempest that displays Claude API usage information: input tokens, output tokens, cache read tokens, and cost. The footer shows both global daily totals and per-project breakdowns using a grouped pill layout. Data is fetched by shelling out to `npx ccusage@latest` every 5 minutes.

## Data Source

- Command: `npx ccusage@latest daily --json --since <YYYYMMDD> --instances`
- Returns global daily totals and per-project breakdowns in a single call
- Token fields used: `inputTokens`, `outputTokens`, `cacheReadTokens`
- Cost field: `totalCost`
- Project slugs match the format `-Users-mflower-tempest-workspaces-code-Tempest-footer` (path with `/` replaced by `-`, leading `-` preserved)

## Architecture

### UsageData (struct)

```
inputTokens: Int
outputTokens: Int
cacheReadTokens: Int
totalCost: Double
```

### UsageService (@Observable, @MainActor)

Single shared instance, injected via SwiftUI environment.

Properties:
- `dailyTotals: UsageData?` — global daily totals
- `projectBreakdowns: [String: UsageData]` — keyed by ccusage project slug
- `lastUpdated: Date?` — timestamp of last successful fetch
- `isStale: Bool` — true if last fetch failed; preserves existing data

Behavior:
- Fetches on init, then every 5 minutes via Timer
- Runs `npx ccusage@latest daily --json --since <today> --instances` via Process
- The Process execution and JSON parsing run in a detached background Task to avoid blocking the main thread. Results are dispatched back to MainActor for property updates.
- Uses `/bin/zsh -l -c` to run the command so that the user's PATH (including nvm/node) is available.
- Parses JSON, updates `dailyTotals` from `totals` key, `projectBreakdowns` from `projects` key
- On failure: sets `isStale = true`, preserves last successful data
- On success: sets `isStale = false`, updates `lastUpdated`

### UsageFooterView (SwiftUI View)

Placed at the bottom of `WorkspaceDetailView`'s VStack (after PaneTreeView).

Inputs:
- `workspacePath: String` — used to derive the ccusage project slug
- Reads `UsageService` from environment

Layout (grouped pills, single row):
- **TODAY pill**: label "TODAY" + input/output/cache tokens + cost
- **PROJECT pill**: label "PROJECT" + input/output/cache tokens + cost (looked up by slug)
- **Right side**: relative timestamp ("Updated 2m ago")

Token display format: K/M suffixes (288, 4.4K, 12.7M).
Cost display: green colored, dollar format ($8.85).
Arrows for direction: ↓ input, ↑ output, ⟳ cache.

States:
- **Loading** (first fetch pending): "Loading..." in pill area
- **Normal**: pills with data
- **Stale**: pills with data + yellow warning indicator near timestamp

Styling:
- `.bar` background (matches toolbar)
- `font(.caption)` scale
- Pills: `rgba(white, 0.05)` background, 6px border radius
- Labels: uppercase, 10px, semibold, 0.45 opacity white
- Values: 0.7 opacity white
- Cost: green (#4caf50 for daily, #66bb6a for project)

### Integration

1. `UsageService` instantiated once in app entry point, injected via `.environment()`
2. `WorkspaceDetailView`: add `UsageFooterView(workspacePath: workspace.path.path)` at end of VStack
3. Path-to-slug helper: replaces `/` with `-` in workspace path. Example: `/Users/mflower/tempest/workspaces/code-Tempest/footer` → `-Users-mflower-tempest-workspaces-code-Tempest-footer` (leading `-` is preserved — this matches ccusage's format)
4. The footer is always visible, including when no panes are active (the "No Active Session" state)

## Error Handling

- If `npx ccusage@latest` is not installed or fails: show last successful data with stale indicator
- If no data has ever been fetched: show "Loading..." state
- Process timeout: reasonable timeout (10 seconds) to prevent hanging

## Refresh Behavior

- 5-minute polling interval via Timer
- Fetches immediately on service creation
- No manual refresh button (polling only)

## Files to Create/Modify

New files:
- `Tempest/Models/UsageData.swift` — UsageData struct
- `Tempest/Models/UsageService.swift` — UsageService class
- `Tempest/Views/UsageFooterView.swift` — footer view

Modified files:
- `Tempest/TempestApp.swift` or `Tempest/Views/ContentView.swift` — instantiate and inject UsageService
- `Tempest/Views/WorkspaceDetailView.swift` — add UsageFooterView to VStack

## Task Dependencies

1. UsageData model (no dependencies)
2. UsageService (depends on UsageData)
3. UsageFooterView (depends on UsageData, UsageService)
4. Integration (depends on all above)
