import Foundation

/// GitHub API comment model
struct GitHubReviewComment: Codable, Sendable {
    let id: Int
    let nodeID: String
    let user: GitHubUser
    let body: String
    let path: String?
    let line: Int?
    let diffHunk: String?

    enum CodingKeys: String, CodingKey {
        case id
        case nodeID = "node_id"
        case user, body, path, line
        case diffHunk = "diff_hunk"
    }

    func toStoredComment() -> StoredComment {
        StoredComment(
            nodeID: nodeID,
            commentID: id,
            author: user.login,
            body: body,
            path: path,
            line: line,
            diffHunk: diffHunk
        )
    }
}

struct GitHubUser: Codable, Sendable {
    let login: String
}

/// Polls GitHub for new review comments on a PR.
@MainActor
final class PRPoller {
    private let pathResolver = PathResolver()
    private var timer: Timer?
    private let interval: TimeInterval

    var onNewComments: ((_ workspace: String, _ comments: [GitHubReviewComment]) -> Void)?

    init(interval: TimeInterval = 60) {
        self.interval = interval
    }

    func startPolling(monitor: PRMonitorState) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.poll(workspace: monitor.workspaceName, repo: monitor.repo, prNumber: monitor.prNumber)
            }
        }
        // Also poll immediately
        Task {
            await poll(workspace: monitor.workspaceName, repo: monitor.repo, prNumber: monitor.prNumber)
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func pollNow(monitor: PRMonitorState) async {
        await poll(workspace: monitor.workspaceName, repo: monitor.repo, prNumber: monitor.prNumber)
    }

    nonisolated static func filterNew(comments: [GitHubReviewComment], seen: Set<String>, prOwner: String, resolvedNodeIDs: Set<String> = []) -> [GitHubReviewComment] {
        comments.filter { comment in
            !seen.contains(comment.nodeID)
            && comment.user.login != prOwner
            && !resolvedNodeIDs.contains(comment.nodeID)
        }
    }

    private func poll(workspace: String, repo: String, prNumber: Int) async {
        do {
            let ghPath = try pathResolver.resolve(binary: "gh", configuredPath: nil)
            let output = try await runCommand(
                ghPath,
                args: ["api", "repos/\(repo)/pulls/\(prNumber)/comments", "--paginate"],
                in: URL(fileURLWithPath: NSHomeDirectory())
            )
            let data = Data(output.utf8)
            var comments = try JSONDecoder().decode([GitHubReviewComment].self, from: data)

            // Filter out comments belonging to resolved threads
            let resolved = await fetchResolvedNodeIDs(ghPath: ghPath, repo: repo, prNumber: prNumber)
            if !resolved.isEmpty {
                comments = comments.filter { !resolved.contains($0.nodeID) }
            }

            if !comments.isEmpty {
                onNewComments?(workspace, comments)
            }
        } catch {
            // Silently skip failed polls — will retry next interval
        }
    }

    /// Fetch node IDs of comments in resolved review threads via GraphQL.
    private func fetchResolvedNodeIDs(ghPath: String, repo: String, prNumber: Int) async -> Set<String> {
        let parts = repo.split(separator: "/")
        guard parts.count == 2 else { return [] }
        let owner = String(parts[0])
        let repoName = String(parts[1])

        let query = """
        query {
          repository(owner: "\(owner)", name: "\(repoName)") {
            pullRequest(number: \(prNumber)) {
              reviewThreads(first: 100) {
                nodes {
                  isResolved
                  comments(first: 1) {
                    nodes { id }
                  }
                }
              }
            }
          }
        }
        """

        do {
            let output = try await runCommand(
                ghPath,
                args: ["api", "graphql", "-f", "query=\(query)"],
                in: URL(fileURLWithPath: NSHomeDirectory())
            )
            let data = Data(output.utf8)
            let response = try JSONDecoder().decode(GraphQLReviewThreadsResponse.self, from: data)
            var ids = Set<String>()
            for thread in response.data.repository.pullRequest.reviewThreads.nodes {
                if thread.isResolved {
                    for comment in thread.comments.nodes {
                        ids.insert(comment.id)
                    }
                }
            }
            return ids
        } catch {
            return []  // If GraphQL fails, don't filter — better to show than to miss
        }
    }

    private func runCommand(_ binary: String, args: [String], in directory: URL) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw PRPollerError.commandFailed(binary, process.terminationStatus)
        }
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

enum PRPollerError: Error {
    case commandFailed(String, Int32)
}

// MARK: - GraphQL response models for resolved thread detection

private struct GraphQLReviewThreadsResponse: Codable {
    let data: GraphQLData
}

private struct GraphQLData: Codable {
    let repository: GraphQLRepository
}

private struct GraphQLRepository: Codable {
    let pullRequest: GraphQLPullRequest
}

private struct GraphQLPullRequest: Codable {
    let reviewThreads: GraphQLReviewThreads
}

private struct GraphQLReviewThreads: Codable {
    let nodes: [GraphQLReviewThread]
}

private struct GraphQLReviewThread: Codable {
    let isResolved: Bool
    let comments: GraphQLComments
}

private struct GraphQLComments: Codable {
    let nodes: [GraphQLComment]
}

private struct GraphQLComment: Codable {
    let id: String
}
