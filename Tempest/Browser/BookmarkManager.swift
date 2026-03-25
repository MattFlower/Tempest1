import Foundation
import CryptoKit
import SwiftUI

// MARK: - Model

struct Bookmark: Codable, Identifiable, Equatable {
    let id: UUID
    var url: String
    var label: String
    let createdAt: Date
    var position: Int
}

struct RepoBookmarks: Codable {
    var version: Int = 1
    var bookmarks: [Bookmark] = []
}

// MARK: - URL Normalization

/// Normalizes a URL for bookmark comparison:
/// - Lowercase scheme and host
/// - Strip trailing slash from path
/// - Preserve path, query, and fragment as-is
func normalizeBookmarkURL(_ urlString: String) -> String {
    guard let components = URLComponents(string: urlString) else {
        return urlString
    }
    var normalized = URLComponents()
    normalized.scheme = components.scheme?.lowercased()
    normalized.host = components.host?.lowercased()
    normalized.port = components.port
    normalized.user = components.user
    normalized.password = components.password
    var path = components.path
    if path.hasSuffix("/") && path != "/" {
        path = String(path.dropLast())
    }
    normalized.path = path
    normalized.query = components.query
    normalized.fragment = components.fragment
    return normalized.string ?? urlString
}

// MARK: - BookmarkManager

@MainActor @Observable
class BookmarkManager {
    private(set) var bookmarks: [Bookmark] = []
    private let filePath: URL
    private let repoPath: URL

    init(repoPath: URL) {
        self.repoPath = repoPath
        let canonical = repoPath.standardizedFileURL.path
        let hash = SHA256.hash(data: Data(canonical.utf8))
        let hashString = hash.compactMap { String(format: "%02x", $0) }.joined()

        let bookmarksDir = AppConfig.configDirURL.appendingPathComponent("bookmarks")
        self.filePath = bookmarksDir.appendingPathComponent("\(hashString).json")

        load()
        updateIndex(hash: hashString, repoPath: canonical)
    }

    // MARK: - CRUD

    func add(url: String, label: String) {
        let normalized = normalizeBookmarkURL(url)
        guard !contains(url: normalized) else { return }
        let position = (bookmarks.map(\.position).max() ?? -1) + 1
        let bookmark = Bookmark(
            id: UUID(),
            url: normalized,
            label: label,
            createdAt: Date(),
            position: position
        )
        bookmarks.append(bookmark)
        save()
    }

    func remove(id: UUID) {
        bookmarks.removeAll { $0.id == id }
        save()
    }

    func update(id: UUID, label: String) {
        guard let index = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        bookmarks[index].label = label
        save()
    }

    func move(fromIndex: Int, toIndex: Int) {
        guard fromIndex != toIndex,
              bookmarks.indices.contains(fromIndex),
              bookmarks.indices.contains(toIndex) else { return }
        let item = bookmarks.remove(at: fromIndex)
        bookmarks.insert(item, at: toIndex)
        for i in bookmarks.indices {
            bookmarks[i].position = i
        }
        save()
    }

    func contains(url: String) -> Bool {
        bookmark(for: url) != nil
    }

    func bookmark(for url: String) -> Bookmark? {
        let normalized = normalizeBookmarkURL(url)
        return bookmarks.first { normalizeBookmarkURL($0.url) == normalized }
    }

    // MARK: - Persistence

    private func load() {
        guard FileManager.default.fileExists(atPath: filePath.path) else { return }
        do {
            let data = try Data(contentsOf: filePath)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(RepoBookmarks.self, from: data)
            bookmarks = decoded.bookmarks.sorted { $0.position < $1.position }
        } catch {
            // Corrupt file — start fresh
            bookmarks = []
        }
    }

    private func save() {
        do {
            let dir = filePath.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let wrapper = RepoBookmarks(bookmarks: bookmarks)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(wrapper)
            try data.write(to: filePath, options: .atomic)
        } catch {
            // Silently fail — bookmarks are not critical
        }
    }

    private func updateIndex(hash: String, repoPath: String) {
        let indexURL = filePath.deletingLastPathComponent().appendingPathComponent("index.json")
        var index: [String: String] = [:]
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            index = decoded
        }
        index[hash] = repoPath
        if let data = try? JSONEncoder().encode(index) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}

// MARK: - Environment Key

private struct BookmarkManagerKey: EnvironmentKey {
    static let defaultValue: BookmarkManager? = nil
}

extension EnvironmentValues {
    var bookmarkManager: BookmarkManager? {
        get { self[BookmarkManagerKey.self] }
        set { self[BookmarkManagerKey.self] = newValue }
    }
}
