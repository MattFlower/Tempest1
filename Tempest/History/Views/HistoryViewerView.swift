import SwiftUI

struct HistoryViewerView: View {
    let store: HistoryStore
    let workspacePath: String?

    @State private var selectedSessionId: String?
    @State private var searchQuery: String = ""
    @State private var searchScope: SearchScope = .allProjects
    @State private var sessions: [SessionSummary] = []
    @State private var messages: [SessionMessage] = []
    @State private var showingMessageStream = false
    @State private var searchTask: Task<Void, Never>?

    private var projectScope: SearchScope? {
        guard let workspacePath else { return nil }
        let encoded = HistoryStore.encodePath(workspacePath)
        return .project(path: encoded)
    }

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
            searchTask?.cancel()
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000) // 300ms debounce
                guard !Task.isCancelled else { return }
                await loadSessions()
            }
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
                projectScope: projectScope,
                showRipgrepHint: !store.isSearchAvailable && !searchQuery.isEmpty,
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
                    projectScope: projectScope,
                    showRipgrepHint: !store.isSearchAvailable && !searchQuery.isEmpty,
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

        let encodedPath = HistoryStore.encodePath(workspacePath)
        searchScope = .project(path: encodedPath)
    }

    private func loadSessions() async {
        let query = searchQuery
        let scope = searchScope
        let s = store

        let result: [SessionSummary]
        if query.isEmpty {
            result = s.sessions(for: scope)
        } else {
            if s.isSearchAvailable {
                result = await s.searchSessions(query: query, scope: scope)
            } else {
                // Ripgrep not available — fall back to listing all and filtering client-side
                result = s.sessions(for: scope).filter { session in
                    session.displayTitle.localizedCaseInsensitiveContains(query)
                }
            }
        }

        sessions = result

        // If the selected session is no longer in the list, clear it
        if let selected = selectedSessionId, !result.contains(where: { $0.id == selected }) {
            selectedSessionId = nil
            messages = []
        }
    }

    private func selectSession(_ id: String) {
        selectedSessionId = id
        let s = store
        Task {
            let msgs = await s.messages(forSession: id)
            await MainActor.run {
                // Guard against a newer selection overwriting this one
                guard selectedSessionId == id else { return }
                messages = msgs
            }
        }
    }
}
