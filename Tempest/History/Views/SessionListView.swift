import SwiftUI

struct SessionListView: View {
    let sessions: [SessionSummary]
    let selectedSessionId: String?
    let searchQuery: Binding<String>
    let searchScope: Binding<SearchScope>
    let projectScope: SearchScope?
    var showRipgrepHint: Bool = false
    let onSelectSession: (String) -> Void

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterNoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private func formatRelativeDate(_ isoString: String) -> String {
        let date = Self.isoFormatter.date(from: isoString)
            ?? Self.isoFormatterNoFraction.date(from: isoString)
        guard let date else { return isoString }
        return Self.relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search sessions...", text: searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !searchQuery.wrappedValue.isEmpty {
                    Button(action: { searchQuery.wrappedValue = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(Color.white.opacity(0.05))

            // Scope toggle
            HStack(spacing: 4) {
                if let projectScope {
                    scopeButton(label: "Current Project", scope: projectScope)
                }
                scopeButton(label: "All Projects", scope: .allProjects)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            Divider()

            // Ripgrep install hint
            if showRipgrepHint {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                    Text("Install ripgrep for full search: brew install ripgrep")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            // Session list
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(sessions) { session in
                        sessionRow(session)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func sessionRow(_ session: SessionSummary) -> some View {
        let isSelected = session.id == selectedSessionId
        return Button(action: { onSelectSession(session.id) }) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let date = session.modifiedAt ?? session.createdAt {
                        Text(formatRelativeDate(date))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if let branch = session.gitBranch {
                        Text(branch)
                            .font(.system(size: 11))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(3)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isSelected ? Color.blue.opacity(0.15) : Color.clear)
            .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }

    private func scopeButton(label: String, scope: SearchScope) -> some View {
        let isActive: Bool = {
            switch (searchScope.wrappedValue, scope) {
            case (.allProjects, .allProjects): return true
            case (.project(let a), .project(let b)): return a == b
            default: return false
            }
        }()
        return Button(label) {
            searchScope.wrappedValue = scope
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(isActive ? Color.accentColor : Color.white.opacity(0.05))
        .foregroundStyle(isActive ? .white : .primary)
        .cornerRadius(4)
    }
}
