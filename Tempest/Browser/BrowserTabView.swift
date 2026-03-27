import SwiftUI

struct BrowserTabView: View {
    let state: BrowserTabState

    @State private var urlFieldText: String = ""
    @Environment(\.bookmarkManager) private var bookmarkManager
    @FocusState private var isURLFieldFocused: Bool
    @State private var showBookmarkEditPopover = false
    @State private var showBookmarkList = false
    @FocusState private var isFindFieldFocused: Bool

    private var isCurrentPageBookmarked: Bool {
        guard !state.currentURL.isEmpty else { return false }
        return bookmarkManager?.contains(url: state.currentURL) ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            browserToolbar
            Divider()
            ZStack(alignment: .top) {
                BrowserWebView(browserState: state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if state.isFindBarVisible {
                    findBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let error = state.errorMessage {
                    let displayURL = state.failedURL ?? state.currentURL
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text("Page Failed to Load")
                            .font(.headline)
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 400)
                        if !displayURL.isEmpty {
                            Text(displayURL)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                                .frame(maxWidth: 400)
                        }
                        Button("Reload") { state.reload() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    .padding(32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                }
            }
        }
        .onAppear {
            urlFieldText = state.currentURL
            if state.shouldFocusURLBar {
                state.shouldFocusURLBar = false
                DispatchQueue.main.async {
                    isURLFieldFocused = true
                }
            }
        }
        .onChange(of: state.currentURL) { _, newURL in
            urlFieldText = newURL
        }
        .onChange(of: state.shouldFocusURLBar) { _, shouldFocus in
            if shouldFocus {
                state.shouldFocusURLBar = false
                DispatchQueue.main.async {
                    isURLFieldFocused = true
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .findInPageRequested)) { _ in
            withAnimation(.easeInOut(duration: 0.15)) {
                state.isFindBarVisible = true
            }
            DispatchQueue.main.async {
                isFindFieldFocused = true
            }
        }
    }

    private var browserToolbar: some View {
        HStack(spacing: 6) {
            Button(action: { state.goBack() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(!state.canGoBack)

            Button(action: { state.goForward() }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(!state.canGoForward)

            Button(action: { state.reload() }) {
                Image(systemName: state.isLoading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)

            TextField("Enter URL", text: $urlFieldText)
                .textFieldStyle(.plain)
                .focused($isURLFieldFocused)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.06))
                .cornerRadius(6)
                .onSubmit {
                    navigateToURL()
                }

            // Bookmark star and list
            if let bookmarkManager {
                Button(action: { toggleBookmark() }) {
                    Image(systemName: isCurrentPageBookmarked ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isCurrentPageBookmarked ? .yellow : .secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(state.currentURL.isEmpty)
                .popover(isPresented: $showBookmarkEditPopover) {
                    BookmarkEditPopover(
                        bookmarkManager: bookmarkManager,
                        url: state.currentURL
                    )
                }

                Button(action: { showBookmarkList.toggle() }) {
                    Image(systemName: "book")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showBookmarkList) {
                    BookmarkListPopover(
                        bookmarkManager: bookmarkManager,
                        onSelect: { url in
                            showBookmarkList = false
                            state.loadURL(url)
                        }
                    )
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.03))
    }

    private var findBar: some View {
        HStack(spacing: 6) {
            TextField("Find in page", text: Binding(
                get: { state.findText },
                set: { newValue in
                    state.findText = newValue
                    if !newValue.isEmpty {
                        state.findInPage(newValue)
                    } else {
                        state.findHasMatch = true
                    }
                }
            ))
            .textFieldStyle(.plain)
            .focused($isFindFieldFocused)
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                !state.findHasMatch && !state.findText.isEmpty
                    ? Color.red.opacity(0.15)
                    : Color.white.opacity(0.06)
            )
            .cornerRadius(6)
            .onSubmit {
                state.findNext()
            }
            .onExitCommand {
                withAnimation(.easeInOut(duration: 0.15)) {
                    state.dismissFind()
                }
            }

            Button(action: { state.findPrevious() }) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(state.findText.isEmpty)

            Button(action: { state.findNext() }) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(state.findText.isEmpty)

            Button(action: {
                withAnimation(.easeInOut(duration: 0.15)) {
                    state.dismissFind()
                }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        .padding(.horizontal, 8)
        .padding(.top, 8)
    }

    private func navigateToURL() {
        let url = urlFieldText.trimmingCharacters(in: .whitespaces)
        state.loadURL(url)
    }

    private func toggleBookmark() {
        guard let bookmarkManager, !state.currentURL.isEmpty else { return }
        if isCurrentPageBookmarked {
            showBookmarkEditPopover = true
        } else {
            let label = state.title.isEmpty || state.title == "New Tab"
                ? state.currentURL
                : state.title
            bookmarkManager.add(url: state.currentURL, label: label)
        }
    }
}

private struct BookmarkEditPopover: View {
    let bookmarkManager: BookmarkManager
    let url: String
    @State private var labelText: String = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Edit Bookmark")
                .font(.system(size: 12, weight: .semibold))

            TextField("Label", text: $labelText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.06))
                .cornerRadius(6)
                .onSubmit {
                    saveLabel()
                    dismiss()
                }

            HStack {
                Button("Remove") {
                    if let bookmark = bookmarkManager.bookmark(for: url) {
                        bookmarkManager.remove(id: bookmark.id)
                    }
                    dismiss()
                }
                .foregroundStyle(.red)

                Spacer()

                Button("Done") {
                    saveLabel()
                    dismiss()
                }
            }
            .font(.system(size: 11))
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 220)
        .onAppear {
            if let bookmark = bookmarkManager.bookmark(for: url) {
                labelText = bookmark.label
            }
        }
    }

    private func saveLabel() {
        if let bookmark = bookmarkManager.bookmark(for: url), !labelText.isEmpty {
            bookmarkManager.update(id: bookmark.id, label: labelText)
        }
    }
}

private struct BookmarkListPopover: View {
    let bookmarkManager: BookmarkManager
    let onSelect: (String) -> Void
    @State private var editingID: UUID?
    @State private var editText: String = ""
    @State private var hoveredID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Bookmarks")
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            Divider()

            if bookmarkManager.bookmarks.isEmpty {
                VStack(spacing: 4) {
                    Text("No bookmarks yet")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("Click the ★ icon to bookmark a page")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(bookmarkManager.bookmarks) { bookmark in
                            bookmarkRow(bookmark)
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
        }
        .frame(width: 280)
    }

    @ViewBuilder
    private func bookmarkRow(_ bookmark: Bookmark) -> some View {
        HStack(spacing: 8) {
            if editingID == bookmark.id {
                TextField("Label", text: $editText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(4)
                    .onSubmit {
                        bookmarkManager.update(id: bookmark.id, label: editText)
                        editingID = nil
                    }
                    .onExitCommand {
                        editingID = nil
                    }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(bookmark.label)
                        .font(.system(size: 12))
                        .lineLimit(1)
                    Text(bookmark.url)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if hoveredID == bookmark.id {
                    Button(action: {
                        bookmarkManager.remove(id: bookmark.id)
                    }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { isHovered in
            hoveredID = isHovered ? bookmark.id : nil
        }
        .onTapGesture {
            if editingID == nil {
                onSelect(bookmark.url)
            }
        }
        .contextMenu {
            Button("Edit Label...") {
                editText = bookmark.label
                editingID = bookmark.id
            }
            Button("Delete", role: .destructive) {
                bookmarkManager.remove(id: bookmark.id)
            }
        }
    }
}
