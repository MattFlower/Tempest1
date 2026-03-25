import SwiftUI

struct PRReviewSheet: View {
    @Bindable var manager: WorkspaceManager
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
            Text("PR Review")
                .font(.title2.bold())

            Text("Enter a pull request number to start reviewing")
                .foregroundStyle(.secondary)
                .font(.callout)

            HStack(spacing: 4) {
                Text("#")
                    .foregroundStyle(.secondary)
                    .font(.title3.monospaced())
                TextField("e.g. 142", text: $prNumberText)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3.monospaced())
                    .onSubmit { if isValid { startReview() } }
                    .accessibilityIdentifier("pr-number-field")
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

                Button("Start Review") { startReview() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid || isLoading)
            }

            if isLoading {
                ProgressView("Fetching PR and creating workspace...")
                    .font(.caption)
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    private func startReview() {
        guard let prNumber = Int(prNumberText) else { return }
        isLoading = true
        errorMessage = nil

        Task {
            do {
                let coordinator = PRReviewCoordinator(manager: manager)
                let workspaceID = try await coordinator.startReview(prNumber: prNumber, repo: repo)
                manager.selectedWorkspaceID = workspaceID
                onDismiss()
            } catch {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }
}
