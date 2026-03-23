import SwiftUI

struct HistoryViewerView: View {
    let database: HistoryDatabase
    let workspacePath: String?

    @State private var selectedSessionId: String?
    @State private var searchQuery: String = ""
    @State private var searchScope: SearchScope = .allProjects
    @State private var sessions: [SessionSummary] = []
    @State private var messages: [SessionMessage] = []
    @State private var showingMessageStream = false

    var body: some View {
        GeometryReader { geo in
            if geo.size.width >= 600 {
                wideLayout
            } else {
                narrowLayout
            }
        }
        .task {
            computeInitialScope()
            await loadSessions()
        }
        .onChange(of: searchQuery) { _, _ in
            Task { await loadSessions() }
        }
        .onChange(of: searchScope) { _, _ in
            Task { await loadSessions() }
        }
    }

    // MARK: - Wide Layout (>= 600pt)

    private var wideLayout: some View {
        HStack(spacing: 0) {
            SessionListView(
                sessions: sessions,
                selectedSessionId: selectedSessionId,
                searchQuery: $searchQuery,
                searchScope: $searchScope,
                onSelectSession: { id in selectSession(id) }
            )
            .frame(width: 280)

            Divider()

            if let sessionId = selectedSessionId,
               let summary = sessions.first(where: { $0.id == sessionId }) {
                MessageStreamView(messages: messages, summary: summary, searchQuery: searchQuery)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Select a Session",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("Choose a session from the list to view its messages.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Narrow Layout (< 600pt)

    private var narrowLayout: some View {
        Group {
            if showingMessageStream,
               let sessionId = selectedSessionId,
               let summary = sessions.first(where: { $0.id == sessionId }) {
                VStack(spacing: 0) {
                    HStack {
                        Button(action: { showingMessageStream = false }) {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text("Sessions")
                            }
                            .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                        Spacer()
                    }
                    .background(Color.white.opacity(0.03))

                    Divider()

                    MessageStreamView(messages: messages, summary: summary, searchQuery: searchQuery)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                SessionListView(
                    sessions: sessions,
                    selectedSessionId: selectedSessionId,
                    searchQuery: $searchQuery,
                    searchScope: $searchScope,
                    onSelectSession: { id in
                        selectSession(id)
                        showingMessageStream = true
                    }
                )
            }
        }
    }

    // MARK: - Data Loading

    private func computeInitialScope() {
        guard let workspacePath else {
            searchScope = .allProjects
            return
        }

        let encodedPath = HistorySyncEngine.encodePath(workspacePath)
        if let projectId = database.projectId(forEncodedPath: encodedPath) {
            searchScope = .project(id: projectId)
        } else {
            searchScope = .allProjects
        }
    }

    private func loadSessions() async {
        let query = searchQuery
        let scope = searchScope
        let db = database

        let result: [SessionSummary] = await Task.detached {
            if query.isEmpty {
                return (try? db.sessions(for: scope)) ?? []
            } else {
                // Append * for prefix matching so "Tempes" matches "Tempest"
                let ftsQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    .split(separator: " ")
                    .map { "\($0)*" }
                    .joined(separator: " ")
                return (try? db.searchSessions(query: ftsQuery, scope: scope)) ?? []
            }
        }.value

        sessions = result

        // If the selected session is no longer in the list, clear it
        if let selected = selectedSessionId, !result.contains(where: { $0.id == selected }) {
            selectedSessionId = nil
            messages = []
        }
    }

    private func selectSession(_ id: String) {
        selectedSessionId = id
        let db = database
        Task.detached {
            let msgs = (try? db.messages(forSession: id)) ?? []
            await MainActor.run {
                messages = msgs
            }
        }
    }
}
