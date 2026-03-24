import SwiftUI

struct FileTreeView: View {
    let files: [FileDiff]
    @Binding var selectedFilePath: String?
    let aiContextPaths: Set<String>

    var body: some View {
        VStack(spacing: 0) {
            // Summary bar
            VStack(alignment: .leading, spacing: 4) {
                Text("Changes")
                    .font(.headline)
                    .foregroundStyle(.primary)

                HStack(spacing: 8) {
                    if modifiedCount > 0 {
                        Text("\(modifiedCount) modified")
                            .foregroundStyle(.cyan)
                    }
                    if addedCount > 0 {
                        Text("\(addedCount) added")
                            .foregroundStyle(.green)
                    }
                    if deletedCount > 0 {
                        Text("\(deletedCount) deleted")
                            .foregroundStyle(.red)
                    }
                }
                .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)

            Divider()

            // File list
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(files) { file in
                        FileRowView(
                            file: file,
                            isSelected: selectedFilePath == file.path,
                            hasAIContext: aiContextPaths.contains(file.path)
                        )
                        .onTapGesture {
                            selectedFilePath = file.path
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var modifiedCount: Int {
        files.filter { $0.status == .modified }.count
    }

    private var addedCount: Int {
        files.filter { $0.status == .added }.count
    }

    private var deletedCount: Int {
        files.filter { $0.status == .deleted }.count
    }
}

struct FileRowView: View {
    let file: FileDiff
    let isSelected: Bool
    let hasAIContext: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(file.status.label)
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(statusColor)
                .frame(width: 14, alignment: .center)

            Text(file.fileName)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(file.status == .deleted ? .secondary : .primary)
                .strikethrough(file.status == .deleted)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            if hasAIContext {
                Text("AI")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.purple)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
        .cornerRadius(4)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }

    private var statusColor: Color {
        switch file.status {
        case .modified: return .cyan
        case .added: return .green
        case .deleted: return .red
        case .renamed: return .orange
        }
    }
}
