import SwiftUI

struct DiffStatsPill: View {
    let stats: DiffStats
    var onTap: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: "+\(stats.additions)")
                .foregroundStyle(.green)
            Text(verbatim: "-\(stats.deletions)")
                .foregroundStyle(.red)
        }
        .font(.caption2.monospaced())
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .stroke(.quaternary, lineWidth: 1)
        )
        .onTapGesture {
            onTap?()
        }
    }
}
