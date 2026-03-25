import SwiftUI

struct DiffHeaderView: View {
    let file: FileDiff
    let hunkIndex: Int
    let totalHunks: Int
    @Binding var displayMode: DiffDisplayMode
    let onPreviousHunk: () -> Void
    let onNextHunk: () -> Void

    var body: some View {
        HStack {
            Text(file.path)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.primary)

            HStack(spacing: 4) {
                Text("+\(file.addedLines)")
                    .foregroundStyle(.green)
                Text("−\(file.deletedLines)")
                    .foregroundStyle(.red)
            }
            .font(.caption.monospaced())

            Spacer()

            // Unified / Side-by-side toggle
            HStack(spacing: 1) {
                Button {
                    displayMode = .unified
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.caption)
                        .frame(width: 24, height: 20)
                        .background(displayMode == .unified ? Color.accentColor.opacity(0.3) : Color.clear)
                }
                .buttonStyle(.plain)

                Button {
                    displayMode = .sideBySide
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.caption)
                        .frame(width: 24, height: 20)
                        .background(displayMode == .sideBySide ? Color.accentColor.opacity(0.3) : Color.clear)
                }
                .buttonStyle(.plain)
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(4)

            if totalHunks > 0 {
                HStack(spacing: 8) {
                    Text("Hunk \(hunkIndex + 1)/\(totalHunks)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button(action: onPreviousHunk) {
                        Image(systemName: "chevron.up")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(hunkIndex <= 0)

                    Button(action: onNextHunk) {
                        Image(systemName: "chevron.down")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(hunkIndex >= totalHunks - 1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }
}
