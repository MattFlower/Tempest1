# PR Feedback Loop Design

Automated PR review comment handling via Claude Channels. When a PR is open, Tempest monitors for inline review comments, routes them to a Claude session via a Channel MCP server, and presents Claude's fixes and draft replies for human approval before pushing and posting.

## Architecture

Six components work together:

1. **PR Poller** (Swift, in Tempest) — periodically checks GitHub for new review comments
2. **Draft Manager** (Swift, in Tempest) — stores outgoing drafts with associated commit info, comment context, and approval state
3. **Dashboard View** (SwiftUI) — replaces the current "coming soon" dashboard stub; shows drafts for review, editing, and approval
4. **HTTP-over-Socket Server** (Swift, in Tempest) — serves HTTP on a Unix domain socket for bidirectional communication with channel servers
5. **Channel MCP Server** (TypeScript/Bun, bundled) — the bridge Claude Code spawns; relays between the socket and Claude's session
6. **Diff View Integration** — new `singleCommit` scope for viewing a draft's changes in isolation

### Data flow

1. Tempest polls GitHub and detects a new review comment
2. Tempest pushes a PR event over the Unix socket (SSE) to the channel server
3. Channel server forwards the event to Claude as a `<channel>` notification
4. Claude reads the comment, assesses whether a code change is needed, and acts:
   - If code change needed: ensures clean repo state, implements fix, commits
   - If question or incorrect suggestion: no code change
5. Claude calls the `submit_draft` MCP tool with the reply text and commit info
6. Channel server POSTs the draft to Tempest via the socket
7. Dashboard shows the draft for review
8. Human reviews, optionally edits, then approves
9. On approval: Tempest pushes the commit (if applicable), then posts the reply to GitHub

## Transport: HTTP over Unix Domain Socket

Tempest runs a single HTTP server over a Unix domain socket at `~/.tempest/pr-channel.sock` with `0600` permissions (owner-only access). All channel server instances connect to this one socket and use URL-based routing.

### Endpoints

| Method | Path | Direction | Purpose |
|--------|------|-----------|---------|
| `GET` | `/workspace/{name}/events` | Tempest → Channel | SSE stream of PR events |
| `POST` | `/workspace/{name}/draft` | Channel → Tempest | Submit a draft reply |

### SSE event format (Tempest → Channel Server)

```
event: review_comment
data: {"node_id":"PRRC_kwDOABC456","author":"reviewer","body":"This should handle nil","path":"Sources/Auth/Login.swift","line":42,"diff_hunk":"@@ -40,6 +40,8 @@..."}
```

### Draft POST body (Channel Server → Tempest)

```json
{
  "node_id": "PRRC_kwDOABC456",
  "reply_text": "Good catch — added a nil guard...",
  "has_code_change": true,
  "commit_description": "Add nil guard in login flow",
  "commit_ref": "qvsvumyl"
}
```

### Security

The Unix domain socket with `0600` permissions restricts access to the current user. No tokens or port management needed. The socket cannot be reached from the network.

### Lifecycle

1. Tempest starts the socket server on first PR monitor activation (lazy startup — no overhead if feature is unused)
2. Each workspace's channel server connects on startup via `TEMPEST_SOCKET_PATH` env var
3. Channel server opens an SSE connection to `/workspace/{name}/events`
4. Tempest pushes SSE events when new comments are detected
5. Channel server POSTs drafts when Claude calls `submit_draft`
6. Socket server shuts down when Tempest quits; socket file is cleaned up

## Channel MCP Server

A TypeScript/Bun process bundled with Tempest (in a `TempestChannel/` directory, similar to `TempestHook/`). Claude Code spawns it as a subprocess and communicates over stdio.

### Capabilities

- `claude/channel` — registers the notification listener with Claude Code
- `tools` — exposes the `submit_draft` tool

### `submit_draft` tool schema

```json
{
  "name": "submit_draft",
  "inputSchema": {
    "type": "object",
    "properties": {
      "node_id": { "type": "string", "description": "GitHub node_id of the comment being replied to" },
      "reply_text": { "type": "string", "description": "The drafted reply text" },
      "has_code_change": { "type": "boolean", "description": "Whether a commit was made for this" },
      "commit_description": { "type": "string", "description": "What was changed and why (only if has_code_change)" },
      "commit_ref": { "type": "string", "description": "The jj change-id or git SHA of the commit (only if has_code_change). Obtain after committing via `jj log -r @ --no-graph -T change_id` or `git rev-parse HEAD`." }
    },
    "required": ["node_id", "reply_text", "has_code_change"]
  }
}
```

### Instructions (system prompt)

The channel's `instructions` string tells Claude how to behave:

- Events arrive as `<channel source="tempest-pr">` containing a PR review comment
- Assess the comment: does it request a code change, ask a question, or make an incorrect suggestion?
- If a code change is warranted:
  - Ensure clean repo state (jj: check if current change is empty/unnamed, run `jj new` if not; git: ensure clean working directory)
  - Implement the fix
  - Commit with a descriptive message
  - Obtain the commit ref (`jj log -r @ --no-graph -T change_id` or `git rev-parse HEAD`)
  - Call `submit_draft` with `has_code_change: true` and the `commit_ref`
- If it's a question or incorrect suggestion:
  - Call `submit_draft` with `has_code_change: false` and a reply that answers the question or explains why the current approach is correct
- Never push code or post replies directly

### Bridge behavior

On startup:
1. Connect to Claude Code over stdio (standard MCP)
2. Connect to Tempest's Unix socket via `TEMPEST_SOCKET_PATH` env var
3. Open SSE connection to `/workspace/{name}/events` (workspace name from `TEMPEST_WORKSPACE` env var)

When an SSE event arrives:
- Forward as `notifications/claude/channel` to Claude with the comment data as content and metadata as `meta`

When Claude calls `submit_draft`:
- POST the draft to `/workspace/{name}/draft` on the socket
- Return `{ content: [{ type: "text", text: "draft submitted" }] }` to Claude

## PR Poller

Per-workspace component that periodically checks GitHub for new review comments.

### Polling behavior

- Default interval: 60 seconds
- Manual "Check Now" button on the dashboard for immediate polling
- Uses `gh api repos/{owner}/{repo}/pulls/{pr_number}/comments` to fetch review comments
- Tracks processed comments by `node_id` to avoid duplicates
- Filters out comments authored by the PR owner

### State

```swift
struct PRMonitorState {
    let workspaceName: String
    let repo: String                    // in "owner/repo" format
    let prNumber: Int
    let prURL: String
    var seenCommentIDs: Set<String>   // node_ids already sent to Claude
    var lastPoll: Date
    var isActive: Bool
}
```

### Lifecycle

- Starts when PR monitoring is activated for a workspace
- Stops when monitoring is deactivated, workspace is closed, or PR is merged/closed

## Draft Manager

A single `DraftManager` (ObservableObject) holds all drafts across all workspaces.

### Data model

```swift
struct PRDraft: Identifiable {
    let id: UUID
    let workspaceName: String
    let repo: String
    let prNumber: Int
    let prURL: String
    let nodeID: String
    var replyText: String
    let hasCodeChange: Bool
    let commitDescription: String?
    let commitRef: String?
    let commentMetadata: CommentMetadata
    var status: DraftStatus
    let createdAt: Date
}

struct CommentMetadata {
    let author: String
    let body: String
    let path: String?
    let line: Int?
    let commentID: Int            // numeric GitHub comment ID (for REST API replies)
}

enum DraftStatus {
    case pending
    case approved
    case sent
    case failed(String)
}
```

### Responsibilities

- Receives drafts from the HTTP socket server and creates `PRDraft` instances, enriching them with `CommentMetadata` (including numeric `commentID`) by looking up the `node_id` against the poller's stored comment data
- Publishes updates for the dashboard to observe
- Supports inline editing of `replyText` before approval
- Coordinates the approval flow (push then reply)

## Dashboard View

Replaces the `ContentUnavailableView` stub in `WorkspaceDetailView` for the `.dashboard` view mode.

### Layout

- **Header bar** — PR number, repo, title, last poll time, "Check Now" button
- **Draft cards** for each pending draft:
  - Original review comment (author, file, line, body)
  - Claude's draft reply (editable)
  - Code change indicator with "View Diff" link (if `hasCodeChange`)
  - "Reply only — no code change" indicator (if `!hasCodeChange`)
  - Action buttons: Approve, Edit Reply, Dismiss
- **Sent drafts** — collapsed to a single row showing status, file, and description
- **Failed drafts** — red with error message

### When no PR is monitored

Shows a prompt to start monitoring (e.g., enter PR number or link to the Open PR flow).

## Diff View Integration

### New scope

```swift
enum DiffScope {
    case currentChange
    case sinceTrunk
    case singleCommit(ref: String)
}
```

### VCS provider changes

- `GitProvider`: `git diff <ref>^..<ref>`
- `JJProvider`: `jj diff -r <change-id>`

### Access points

- **From dashboard:** "View Diff" link on a pending draft switches to Diff View with `singleCommit(ref: draft.commitRef)`
- **From Diff View scope picker:** new option listing pending drafts by commit description

Existing diff rendering, file tree, and hunk navigation all work unchanged — they consume the same unified diff format.

## Session Setup

### MCP config generation

When PR monitoring is activated, Tempest writes a settings file that includes the channel server:

```json
{
  "mcpServers": {
    "tempest-pr": {
      "command": "bun",
      "args": ["<path-to-bundled-channel-server>/channel.ts"],
      "env": {
        "TEMPEST_SOCKET_PATH": "~/.tempest/pr-channel.sock",
        "TEMPEST_WORKSPACE": "auth-refactor"
      }
    }
  }
}
```

### Integration with SessionManager

Extends the existing `createNewHookedSession()` pattern. When PR monitoring is active, the settings file includes the channel MCP server config. The Claude session starts with `--dangerously-load-development-channels server:tempest-pr` during the research preview.

### Lifecycle

- PR monitoring activated → config written → Claude session started with channel
- PR monitoring deactivated → session ends, channel server disconnects
- Workspace closed → everything cleaned up

## Approval Flow

### Approve

1. Set status to `.approved` (UI updates immediately)
2. If `hasCodeChange`: push the branch
   - jj: `jj git push`
   - git: `git push`
   - Note: push sends the entire branch, not a single commit. If multiple drafts are pending with code changes, approving any one of them will push all committed changes on the branch. This is intentional — partial branch pushes add significant complexity for little benefit.
   - If push fails → set status to `.failed(errorMessage)`, stop
3. Post the reply to GitHub via `gh api`
   - Uses the numeric `commentID` stored in `CommentMetadata` (not the `node_id`, which is for dedup/identity)
   - For review comments: `gh api repos/{owner}/{repo}/pulls/{pr_number}/comments -f body="..." -F in_reply_to={commentID}`
   - If reply fails → `.failed("Reply failed but code was pushed")`
4. Set status to `.sent`

### Edit

- "Edit Reply" makes `replyText` editable inline (TextEditor replaces static text)
- Save/cancel buttons appear
- Can edit multiple times before approving

### Dismiss

- "Dismiss" shows a confirmation with two options:
  - **Dismiss & Abandon** — removes the draft and abandons the commit
  - **Dismiss & Keep** — removes the draft but leaves the commit in the repo
- Default is Dismiss & Abandon

### Abandon behavior by VCS

- **jj:** `jj abandon <change-id>` — works cleanly regardless of commit position
- **git (latest commit):** `git reset --hard <commitRef>~1`
- **git (not latest):** opens a shell tab with `git rebase -i <commitRef>~1` and shows a message telling the user which commit line to delete

## Future considerations (out of scope)

- CI/workflow failure handling (currently only review comments)
- Dashboard filtering/grouping by repo or workspace
- Multi-workspace "all drafts" view
- Terminal injection fallback if channels are blocked by org policy
- Batch approval of multiple drafts
- Auto-retry failed replies
