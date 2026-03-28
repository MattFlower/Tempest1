import SwiftUI

struct LinkPRSheet: View {
    @Bindable var manager: WorkspaceManager
    let workspace: TempestWorkspace
    let repo: SourceRepo
    let onDismiss: () -> Void

    @State private var prNumberText = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var isValid: Bool {
        Int(prNumberText) != nil && !prNumberText.isEmpty
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("Link PR")
                .font(.title2.bold())

            Text("Enter a pull request number to link with this workspace")
                .foregroundStyle(.secondary)
                .font(.callout)

            HStack(spacing: 4) {
                Text("#")
                    .foregroundStyle(.secondary)
                    .font(.title3.monospaced())
                TextField("e.g. 142", text: $prNumberText)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3.monospaced())
                    .onSubmit { if isValid { linkPR() } }
                    .accessibilityIdentifier("link-pr-number-field")
            }

            if let error = errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Link PR") { linkPR() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid || isLoading)
            }

            if isLoading {
                ProgressView("Fetching PR info...")
                    .font(.caption)
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    private func linkPR() {
        guard let prNumber = Int(prNumberText) else { return }
        isLoading = true
        errorMessage = nil

        Task {
            do {
                let pathResolver = PathResolver()
                let gitPath = try pathResolver.resolve(binary: "git", configuredPath: manager.config.gitPath)
                let ghPath = try pathResolver.resolve(binary: "gh", configuredPath: manager.config.ghPath)

                // Resolve owner/repo from git remote
                let remoteURL = try await runCommand(gitPath, args: ["remote", "get-url", "origin"], in: repo.path)
                guard let ownerRepo = PRReviewCoordinator.parseGitHubRemote(remoteURL) else {
                    errorMessage = "Could not parse GitHub remote"
                    isLoading = false
                    return
                }

                // Fetch PR metadata
                let json = try await runCommand(
                    ghPath,
                    args: ["pr", "view", "\(prNumber)", "--repo", ownerRepo, "--json", "title,headRefName,url,author"],
                    in: URL(fileURLWithPath: NSHomeDirectory())
                )
                let prInfo = try GitHubPRInfo.parse(from: json, number: prNumber)

                // Extract author login from the JSON (GitHubPRInfo doesn't include it)
                let prOwner = Self.extractAuthorLogin(from: json) ?? ""

                // Store the PR state for this workspace
                manager.prStates[workspace.path.path] = OpenPRState(
                    bookmarkName: nil,
                    prURL: prInfo.url
                )

                // Start PR monitoring
                manager.startPRMonitor(
                    workspace: workspace,
                    repo: ownerRepo,
                    prNumber: prNumber,
                    prURL: prInfo.url,
                    prOwner: prOwner
                )

                onDismiss()
            } catch {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }

    static func extractAuthorLogin(from json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let author = dict["author"] as? [String: Any],
              let login = author["login"] as? String else { return nil }
        return login
    }

    @discardableResult
    private func runCommand(_ binary: String, args: [String], in directory: URL) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = args
                process.currentDirectoryPath = directory.path
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                do {
                    try process.run()
                    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                    let stderr = String(data: stderrData, encoding: .utf8) ?? ""
                    if process.terminationStatus != 0 {
                        continuation.resume(throwing: TempestError.commandFailed(
                            command: "\(binary) \(args.joined(separator: " "))",
                            exitCode: process.terminationStatus,
                            stderr: stderr
                        ))
                    } else {
                        continuation.resume(returning: stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
