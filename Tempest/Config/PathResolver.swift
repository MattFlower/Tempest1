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

    private static func captureLoginShellPATH() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", "echo $PATH"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !path.isEmpty {
                return path
            }
        } catch {
            // Fall through to default
        }

        return "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    }
}
