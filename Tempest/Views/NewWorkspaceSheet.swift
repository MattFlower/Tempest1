import SwiftUI

struct NewWorkspaceSheet: View {
    let repo: SourceRepo
    var manager: WorkspaceManager
    let onDismiss: () -> Void

    @State private var workspaceName = ""
    @State private var branchName = ""
    @State private var branchManuallyEdited = false
    @State private var isUpdatingBranchFromWorkspace = false
    @State private var isCreating = false
    @State private var errorMessage: String?

    private var isGitRepo: Bool {
        manager.vcsType(for: repo) == .git
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("New Workspace")
                .font(.headline)

            Text("Create a new workspace in \(repo.name)")
                .foregroundStyle(.secondary)

            TextField("Workspace name", text: $workspaceName)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("workspace-name-field")
                .onSubmit { createWorkspace() }
                .onChange(of: workspaceName) { _, newValue in
                    if !branchManuallyEdited {
                        isUpdatingBranchFromWorkspace = true
                        branchName = newValue
                        isUpdatingBranchFromWorkspace = false
                    }
                }

            if isGitRepo {
                TextField("Branch name", text: $branchName)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("branch-name-field")
                    .onChange(of: branchName) { _, _ in
                        // Only mark as manually edited if this change
                        // was NOT triggered by workspace name auto-sync
                        if !isUpdatingBranchFromWorkspace {
                            branchManuallyEdited = true
                        }
                    }
            }

            if let error = errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.caption)
            }

            HStack {
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("Create") { createWorkspace() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValidName || (isGitRepo && !isValidBranch) || isCreating)
                    .accessibilityIdentifier("create-workspace-button")
            }
        }
        .padding(24)
        .frame(width: 350)
    }

    private var isValidName: Bool {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|. ")
        return !workspaceName.isEmpty
            && workspaceName.rangeOfCharacter(from: invalid) == nil
            && !manager.workspaces(for: repo).contains { $0.name == workspaceName }
    }

    private var isValidBranch: Bool {
        guard !branchName.isEmpty else { return false }
        if branchName.contains("..") { return false }
        if branchName.hasPrefix(".") { return false }
        let invalidBranch = CharacterSet(charactersIn: ":\\~ ")
            .union(.controlCharacters)
        return branchName.rangeOfCharacter(from: invalidBranch) == nil
    }

    private func createWorkspace() {
        guard isValidName else {
            errorMessage = workspaceName.isEmpty ? nil : "Invalid name or name already in use."
            return
        }
        if isGitRepo && !isValidBranch {
            errorMessage = "Invalid branch name."
            return
        }
        isCreating = true
        errorMessage = nil

        Task {
            do {
                try await manager.createWorkspace(
                    name: workspaceName,
                    for: repo,
                    branch: isGitRepo ? branchName : nil
                )
                onDismiss()
            } catch {
                errorMessage = error.localizedDescription
                isCreating = false
            }
        }
    }
}
