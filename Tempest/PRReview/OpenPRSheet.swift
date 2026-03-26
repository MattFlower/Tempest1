import SwiftUI

struct OpenPRSheet: View {
    @Bindable var manager: WorkspaceManager
    let workspace: TempestWorkspace
    let repo: SourceRepo
    let vcsType: VCSType
    let onDismiss: () -> Void
    let onPRCreated: (String) -> Void

    @State private var bookmarkName: String = ""
    @State private var prTitle: String = ""
    @State private var prBody: String = ""
    @State private var isLoading = false
    @State private var isLoadingDefaults = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            Text("Open PR")
                .font(.title2.bold())

            if vcsType == .jj {
                Text("Set a bookmark and push to create a draft PR")
                    .foregroundStyle(.secondary)
                    .font(.callout)

                HStack(spacing: 4) {
                    Text("Bookmark")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                    TextField("e.g. my-feature", text: $bookmarkName)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .onSubmit { if canSubmit { openPR() } }
                        .accessibilityIdentifier("bookmark-name-field")
                }
            } else {
                Text("Push current branch and create a draft PR")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Title")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                TextField("PR title", text: $prTitle)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("pr-title-field")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Description")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                TextEditor(text: $prBody)
                    .font(.body)
                    .frame(minHeight: 80, maxHeight: 200)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                    .accessibilityIdentifier("pr-body-field")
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

                Button("Open PR") { openPR() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }

            if isLoading {
                ProgressView("Pushing and creating PR...")
                    .font(.caption)
            }
        }
        .padding(24)
        .frame(width: 450)
        .onAppear {
            bookmarkName = workspace.name
            loadDefaults()
        }
    }

    private var canSubmit: Bool {
        !isLoading && !isLoadingDefaults && !prTitle.isEmpty && (vcsType != .jj || !bookmarkName.isEmpty)
    }

    private func loadDefaults() {
        isLoadingDefaults = true
        let coordinator = OpenPRCoordinator(manager: manager)
        let bookmark = vcsType == .jj ? workspace.name : nil

        Task {
            do {
                let defaults = try await coordinator.defaultTitleAndBody(
                    workspace: workspace, repo: repo, bookmarkName: bookmark
                )
                prTitle = defaults.title
                prBody = defaults.body
            } catch {
                // Non-fatal — user can still type manually
            }
            isLoadingDefaults = false
        }
    }

    private func openPR() {
        isLoading = true
        errorMessage = nil

        Task {
            do {
                let coordinator = OpenPRCoordinator(manager: manager)
                let bookmark = vcsType == .jj ? bookmarkName : nil
                let url = try await coordinator.openPR(
                    workspace: workspace, repo: repo, bookmarkName: bookmark,
                    title: prTitle, body: prBody
                )

                manager.prStates[workspace.path.path] = OpenPRState(
                    bookmarkName: bookmark,
                    prURL: url
                )

                onPRCreated(url)
                onDismiss()
            } catch {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }
}
