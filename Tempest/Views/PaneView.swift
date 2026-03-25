import SwiftUI
import AppKit
import GhosttyTerminal

/// Wraps TempestTerminalView and grabs first responder when shouldFocus is true.
/// Matches the correct AppTerminalView by comparing its controller to our TerminalViewState's controller.
struct TerminalFocusWrapper: View {
    let terminalState: TerminalViewState
    let shouldFocus: Bool

    var body: some View {
        TempestTerminalView(terminalState: terminalState)
            .onAppear { requestFocus() }
            .onChange(of: shouldFocus) { _, focused in
                if focused { requestFocus() }
            }
    }

    private func requestFocus() {
        guard shouldFocus else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let window = NSApp.keyWindow else { return }
            let targetController = terminalState.controller
            if let terminalNSView = findTerminalView(matching: targetController, in: window.contentView) {
                window.makeFirstResponder(terminalNSView)
            }
        }
    }

    /// Walk the view hierarchy to find the AppTerminalView whose controller matches ours.
    private func findTerminalView(matching controller: TerminalController, in view: NSView?) -> NSView? {
        guard let view = view else { return nil }
        if let tv = view as? GhosttyTerminal.TerminalView, tv.controller === controller {
            return tv
        }
        for subview in view.subviews {
            if let found = findTerminalView(matching: controller, in: subview) {
                return found
            }
        }
        return nil
    }
}

struct PaneView: View {
    let pane: Pane
    let isFocused: Bool
    let isMaximized: Bool
    let workspacePath: String?
    @Environment(\.historyStore) private var historyStore
    let onSelectTab: (UUID) -> Void
    let onCloseTab: (UUID) -> Void
    let onAddShell: () -> Void
    let onAddClaude: () -> Void
    let onResumeClaude: () -> Void
    let onAddBrowser: () -> Void
    let onAddHistory: () -> Void
    let onAddMarkdown: () -> Void
    let onFocus: () -> Void
    let onStartNewSession: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            paneTabBar

            ZStack {
                // Keep all terminal views alive so switching tabs doesn't destroy sessions.
                // Hidden terminals use opacity(0) but remain in the hierarchy.
                ForEach(pane.tabs.filter { $0.terminalState != nil }) { tab in
                    let isSelected = tab.id == pane.selectedTabID
                    TerminalFocusWrapper(terminalState: tab.terminalState!, shouldFocus: isFocused && isSelected)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(tab.id)
                        .opacity(isSelected ? 1 : 0)
                        .allowsHitTesting(isSelected)
                }

                // Keep all browser views alive (same pattern as terminals)
                ForEach(pane.tabs.filter { $0.browserState != nil }) { tab in
                    let isSelected = tab.id == pane.selectedTabID
                    BrowserTabView(state: tab.browserState!)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(tab.id)
                        .opacity(isSelected ? 1 : 0)
                        .allowsHitTesting(isSelected)
                }

                // Non-terminal tabs (only rendered when selected)
                if let tab = pane.selectedTab {
                    if tab.kind == .historyViewer {
                        if let store = historyStore {
                            HistoryViewerView(store: store, workspacePath: workspacePath)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .id(tab.id)
                        } else {
                            Text("History store not available")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else if tab.kind == .markdownViewer, let filePath = tab.markdownFilePath {
                        MarkdownViewerView(filePath: filePath)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .id(tab.id)
                    } else if tab.terminalState == nil && !tab.isAlive {
                        // Resume failed placeholder
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text("Session could not be resumed")
                                .font(.headline)
                            Button("Start New Session") {
                                onStartNewSession?()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if tab.terminalState == nil && tab.kind != .historyViewer && tab.kind != .browser && tab.kind != .markdownViewer {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }

                if pane.tabs.isEmpty {
                    ContentUnavailableView(
                        "No Tabs",
                        systemImage: "terminal",
                        description: Text("This pane has no tabs.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .border(isFocused ? Color.blue.opacity(0.4) : Color.white.opacity(0.12),
                width: isFocused ? 2 : 1)
        .cornerRadius(4)
        .contentShape(Rectangle())
        .onTapGesture { onFocus() }
        .accessibilityIdentifier("pane-view")
    }

    private var paneTabBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(pane.tabs) { tab in
                        paneTabButton(tab: tab)
                    }
                }
            }

            Spacer()

            if isMaximized {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .help("Maximized — ⌘⇧Return to restore")
            }

            Menu {
                Button("Shell") { onAddShell() }
                Button("Claude") { onAddClaude() }
                Button("Claude (continue)") { onResumeClaude() }
                Button("Browser") { onAddBrowser() }
                Button("Chat History") { onAddHistory() }
                Button("Markdown File") { onAddMarkdown() }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } primaryAction: {
                onAddShell()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 6)
            .help("New Tab")
            .accessibilityIdentifier("pane-add-tab")
        }
        .background(Color.white.opacity(0.03))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func paneTabButton(tab: PaneTab) -> some View {
        let isSelected = tab.id == pane.selectedTabID
        return Button(action: { onSelectTab(tab.id) }) {
            HStack(spacing: 4) {
                if tab.kind == .browser {
                    Image(systemName: "globe")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .frame(width: 5)
                } else {
                    Circle()
                        .fill(tabIndicatorColor(tab: tab))
                        .frame(width: 5, height: 5)
                }

                Text(tab.label)
                    .font(.system(size: 11))
                    .lineLimit(1)

                Button(action: { onCloseTab(tab.id) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(isSelected
                ? (isFocused ? Color.blue.opacity(0.15) : Color.white.opacity(0.06))
                : Color.clear)
            .overlay(alignment: .bottom) {
                if isSelected {
                    Rectangle()
                        .fill(isFocused ? Color.blue.opacity(0.5) : Color.white.opacity(0.3))
                        .frame(height: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func tabIndicatorColor(tab: PaneTab) -> Color {
        if let state = tab.activityState {
            switch state {
            case .working: return .green
            case .needsInput: return .red
            case .idle: return .gray
            }
        }
        return tab.isAlive ? .green : .yellow
    }
}
