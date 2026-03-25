import Foundation

struct AppConfig: Codable, Equatable {
    var workspaceRoot: String
    var jjPath: String?
    var gitPath: String?
    var claudePath: String?
    var ghPath: String?
    var claudeArgs: [String]

    nonisolated(unsafe) static var configDirURL: URL = {
        if let override = ProcessInfo.processInfo.environment["TEMPEST_CONFIG_DIR"] {
            return URL(fileURLWithPath: override)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".config/tempest")
    }()

    static var configFileURL: URL {
        configDirURL.appendingPathComponent("config.json")
    }

    static var reposFileURL: URL {
        configDirURL.appendingPathComponent("repos.json")
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.workspaceRoot = home.appendingPathComponent("tempest/workspaces").path
        self.jjPath = nil
        self.gitPath = nil
        self.claudePath = nil
        self.ghPath = nil
        self.claudeArgs = ["--dangerously-skip-permissions"]
    }

    // MARK: - Config file

    func save(to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }

    static func load(from url: URL) throws -> AppConfig {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return AppConfig()
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(AppConfig.self, from: data)
    }

    // MARK: - Repos list

    static func saveRepoPaths(_ paths: [String], to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(paths)
        try data.write(to: url, options: .atomic)
    }

    static func loadRepoPaths(from url: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return []
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([String].self, from: data)
    }
}
