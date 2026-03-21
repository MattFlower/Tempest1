import SwiftUI

struct NewWorkspaceSheet: View {
    let repo: SourceRepo
    var manager: WorkspaceManager
    let onDismiss: () -> Void

    @State private var workspaceName = ""
    @State private var isCreating = false
    @State private var errorMessage: String?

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
                    .disabled(!isValidName || isCreating)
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

    private func createWorkspace() {
        guard isValidName else {
            errorMessage = workspaceName.isEmpty ? nil : "Invalid name or name already in use."
            return
        }
        isCreating = true
        errorMessage = nil

        Task {
            do {
                try await manager.createWorkspace(name: workspaceName, for: repo)
                onDismiss()
            } catch {
                errorMessage = error.localizedDescription
                isCreating = false
            }
        }
    }
}
