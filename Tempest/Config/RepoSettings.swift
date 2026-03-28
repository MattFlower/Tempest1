import Foundation

struct RepoSettings: Codable, Equatable {
    var prepareScript: String = ""

    static var fileURL: URL {
        AppConfig.configDirURL.appendingPathComponent("repo-settings.json")
    }

    static func loadAll(from url: URL) -> [String: RepoSettings] {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: RepoSettings].self, from: data)
        else { return [:] }
        return dict
    }

    static func saveAll(_ settings: [String: RepoSettings], to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
