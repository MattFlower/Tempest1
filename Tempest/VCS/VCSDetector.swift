import Foundation

enum VCSDetector {
    /// Auto-detect VCS for a repository directory.
    /// Checks for .jj first (preferred), then .git.
    static func detect(for repoPath: URL) throws -> VCSProvider {
        let jjDir = repoPath.appendingPathComponent(".jj")
        if FileManager.default.fileExists(atPath: jjDir.path) {
            return JJProvider(repoPath: repoPath)
        }

        let gitDir = repoPath.appendingPathComponent(".git")
        if FileManager.default.fileExists(atPath: gitDir.path) {
            throw TempestError.gitNotYetSupported
        }

        throw TempestError.notARepository(path: repoPath)
    }
}
