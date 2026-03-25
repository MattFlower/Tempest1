import Foundation

struct PathResolver {
    private let cachedPATH: String

    init() {
        cachedPATH = Self.captureLoginShellPATH()
    }

    /// Resolve a binary path: use configuredPath if set, otherwise search PATH.
    func resolve(binary: String, configuredPath: String?) throws -> String {
        if let explicit = configuredPath {
            guard FileManager.default.isExecutableFile(atPath: explicit) else {
                throw TempestError.commandFailed(
                    command: binary,
                    exitCode: 127,
                    stderr: "Configured path '\(explicit)' is not executable"
                )
            }
            return explicit
        }

        let dirs = cachedPATH.split(separator: ":").map(String.init)
        for dir in dirs {
            let candidate = (dir as NSString).appendingPathComponent(binary)
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        throw TempestError.commandFailed(
            command: binary,
            exitCode: 127,
            stderr: "'\(binary)' not found in PATH"
        )
    }

    /// Well-known binary install locations that may not be in the login shell PATH.
    private static let additionalSearchPaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/.local/bin",       // Claude Code native installer
            "\(home)/.cargo/bin",       // Rust/cargo (jj often installed via cargo)
            "/opt/homebrew/bin",        // Homebrew on Apple Silicon
            "/usr/local/bin",           // Homebrew on Intel / standard location
        ]
    }()

    private static func captureLoginShellPATH() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", "echo $PATH"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        var shellPATH = "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

        do {
            try process.run()
            // readDataToEndOfFile blocks until EOF (process exit). Do NOT call
            // waitUntilExit() — it pumps the run loop on the main thread, which
            // can trigger re-entrant SwiftUI layout and nested Process launches,
            // causing a null-pointer crash.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !path.isEmpty {
                shellPATH = path
            }
        } catch {
            // Use default
        }

        // Append well-known paths that may be missing from the login shell
        let existingDirs = Set(shellPATH.split(separator: ":").map(String.init))
        let missing = additionalSearchPaths.filter { !existingDirs.contains($0) }
        if !missing.isEmpty {
            shellPATH += ":" + missing.joined(separator: ":")
        }

        return shellPATH
    }
}
