import SwiftUI

struct DraftCardView: View {
    @Binding var draft: PRDraft
    let onApprove: () -> Void
    let onDismiss: () -> Void
    let onViewDiff: () -> Void

    @State private var isEditing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header: status + file info
            HStack {
                statusBadge
                Text("@\(draft.commentMetadata.author)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                if let path = draft.commentMetadata.path {
                    Text("on")
                        .foregroundStyle(.tertiary)
                        .font(.caption)
                    Text("\(path)\(draft.commentMetadata.line.map { ":\($0)" } ?? "")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(draft.createdAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(10)

            Divider()

            // Original comment
            VStack(alignment: .leading, spacing: 4) {
                Text("REVIEW COMMENT")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text(draft.commentMetadata.body)
                    .font(.callout)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.3))

            Divider()

            // Draft reply
            VStack(alignment: .leading, spacing: 4) {
                Text("DRAFT REPLY")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                if isEditing {
                    TextEditor(text: $draft.replyText)
                        .font(.callout)
                        .frame(minHeight: 60)
                        .scrollContentBackground(.hidden)
                        .background(.quaternary.opacity(0.2))
                        .cornerRadius(4)
                    HStack {
                        Button("Save") { isEditing = false }
                            .controlSize(.small)
                        Button("Cancel") { isEditing = false }
                            .controlSize(.small)
                    }
                } else {
                    Text(draft.replyText)
                        .font(.callout)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.2))
                        .cornerRadius(4)
                }
            }
            .padding(10)

            // Code change indicator
            if draft.hasCodeChange {
                Divider()
                HStack {
                    Image(systemName: "diamond.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                    Text("Code change:")
                        .foregroundStyle(.green)
                        .font(.caption)
                    Text(draft.commitDescription ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("View Diff") { onViewDiff() }
                        .font(.caption)
                        .controlSize(.small)
                }
                .padding(10)
                .background(.green.opacity(0.05))
            } else {
                Divider()
                HStack {
                    Image(systemName: "bubble.left")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    Text("Reply only — no code change")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                .padding(10)
            }

            // Actions (only for pending)
            if draft.status == .pending {
                Divider()
                HStack(spacing: 8) {
                    Button("Approve") { onApprove() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    Button("Edit Reply") { isEditing = true }
                        .controlSize(.small)
                    Button("Dismiss") { onDismiss() }
                        .controlSize(.small)
                }
                .padding(10)
            }

            // Failed error
            if case .failed(let message) = draft.status {
                Divider()
                Text(message)
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.05))
            }
        }
        .background(.quaternary.opacity(0.15))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch draft.status {
        case .pending:
            Label("PENDING", systemImage: "circle.fill")
                .font(.caption2.bold())
                .foregroundStyle(.orange)
        case .approved:
            Label("APPROVED", systemImage: "circle.fill")
                .font(.caption2.bold())
                .foregroundStyle(.blue)
        case .sent:
            Label("SENT", systemImage: "circle.fill")
                .font(.caption2.bold())
                .foregroundStyle(.green)
        case .failed:
            Label("FAILED", systemImage: "circle.fill")
                .font(.caption2.bold())
                .foregroundStyle(.red)
        }
    }

    private var borderColor: Color {
        switch draft.status {
        case .pending: .orange.opacity(0.3)
        case .approved: .blue.opacity(0.3)
        case .sent: .green.opacity(0.3)
        case .failed: .red.opacity(0.3)
        }
    }
}
