import SwiftUI

struct RepoSettingsSheet: View {
    let repo: SourceRepo
    var manager: WorkspaceManager
    let onDismiss: () -> Void

    @State private var prepareScript: String = ""
    @State private var testOutput: String = ""
    @State private var testExitCode: Int32?
    @State private var isRunning = false
    @State private var runTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 16) {
            Text("Repository Settings")
                .font(.headline)

            Text(repo.name)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Prepare workspace script")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Text("Runs in the workspace directory after each new workspace is created.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                TextEditor(text: $prepareScript)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 100, maxHeight: 200)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color(nsColor: .separatorColor))
                    )
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button(action: testRun) {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.caption)
                            Text("Test Run")
                        }
                    }
                    .disabled(prepareScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isRunning)

                    if isRunning {
                        ProgressView()
                            .controlSize(.small)
                    } else if let code = testExitCode {
                        Image(systemName: code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(code == 0 ? .green : .red)
                        Text(code == 0 ? "Success" : "Exit code \(code)")
                            .font(.caption)
                            .foregroundStyle(code == 0 ? .green : .red)
                    }

                    Spacer()
                }

                if !testOutput.isEmpty {
                    ScrollView {
                        Text(testOutput)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 150)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color(nsColor: .separatorColor))
                    )
                }
            }

            HStack {
                Button("Cancel") {
                    cancelAndDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 450)
        .onAppear {
            let settings = manager.repoSettings[repo.path.path] ?? RepoSettings()
            prepareScript = settings.prepareScript
        }
    }

    private func testRun() {
        isRunning = true
        testOutput = ""
        testExitCode = nil

        runTask = Task {
            let result = await manager.runPrepareScript(script: prepareScript, in: repo.path)
            guard !Task.isCancelled else { return }
            isRunning = false
            testExitCode = result.exitCode
            testOutput = result.output
        }
    }

    private func save() {
        var settings = manager.repoSettings[repo.path.path] ?? RepoSettings()
        settings.prepareScript = prepareScript
        manager.updateRepoSettings(for: repo, settings)
        cancelAndDismiss()
    }

    private func cancelAndDismiss() {
        runTask?.cancel()
        onDismiss()
    }
}
