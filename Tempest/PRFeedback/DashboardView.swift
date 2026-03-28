import SwiftUI

struct DashboardView: View {
    let workspace: TempestWorkspace
    @Bindable var draftManager: DraftManager
    let monitor: PRMonitorState?
    let onCheckNow: () -> Void
    let onViewDiff: (String) -> Void   // commit ref
    let onDismissAbandon: (PRDraft) -> Void
    let onApprove: (PRDraft) -> Void

    @State private var draftToDismiss: PRDraft?
    @State private var showDismissConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            DashboardHeaderView(monitor: monitor, onCheckNow: onCheckNow)

            Divider()

            if monitor == nil {
                ContentUnavailableView(
                    "No PR Monitored",
                    systemImage: "eye.slash",
                    description: Text("Open a PR to start monitoring for review comments.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let workspaceDrafts = draftManager.drafts(for: workspace.name)
                if workspaceDrafts.isEmpty {
                    ContentUnavailableView(
                        "No Drafts",
                        systemImage: "tray",
                        description: Text("Waiting for review comments...")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(pendingIndices, id: \.self) { index in
                                DraftCardView(
                                    draft: $draftManager.drafts[index],
                                    onApprove: { onApprove(draftManager.drafts[index]) },
                                    onDismiss: {
                                        draftToDismiss = draftManager.drafts[index]
                                        showDismissConfirmation = true
                                    },
                                    onViewDiff: {
                                        if let ref = draftManager.drafts[index].commitRef {
                                            onViewDiff(ref)
                                        }
                                    }
                                )
                            }

                            ForEach(completedIndices, id: \.self) { index in
                                DraftCardView(
                                    draft: $draftManager.drafts[index],
                                    onApprove: {},
                                    onDismiss: {},
                                    onViewDiff: {}
                                )
                                .opacity(0.7)
                            }
                        }
                        .padding(16)
                    }
                }
            }
        }
        .alert("Dismiss Draft", isPresented: $showDismissConfirmation) {
            Button("Dismiss & Abandon", role: .destructive) {
                if let draft = draftToDismiss {
                    onDismissAbandon(draft)
                }
            }
            Button("Dismiss & Keep") {
                if let draft = draftToDismiss {
                    draftManager.dismiss(draftID: draft.id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Remove this draft? 'Abandon' will also remove the commit from the repository.")
        }
    }

    private var pendingIndices: [Int] {
        draftManager.drafts.indices.filter {
            draftManager.drafts[$0].workspaceName == workspace.name &&
            draftManager.drafts[$0].status == .pending
        }
    }

    private var completedIndices: [Int] {
        draftManager.drafts.indices.filter {
            draftManager.drafts[$0].workspaceName == workspace.name &&
            draftManager.drafts[$0].status != .pending
        }
    }
}
