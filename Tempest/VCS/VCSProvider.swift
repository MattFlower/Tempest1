import Foundation

enum VCSType {
    case jj, git
}

protocol VCSProvider: Sendable {
    var vcsType: VCSType { get }
    func createWorkspace(name: String, at path: URL, branch: String?, useExistingBranch: Bool) async throws -> TempestWorkspace
    func listWorkspaceNames() async throws -> [String]
    func archiveWorkspace(_ workspace: TempestWorkspace) async throws
    func diff(for workspace: TempestWorkspace, contextLines: Int, scope: DiffScope) async throws -> String
    func status(for workspace: TempestWorkspace) async throws -> String
    func bookmarkName(for workspace: TempestWorkspace) async throws -> String?
    func diffStats(for workspace: TempestWorkspace) async throws -> DiffStats
}

extension VCSProvider {
    func bookmarkName(for workspace: TempestWorkspace) async throws -> String? { nil }
    func diffStats(for workspace: TempestWorkspace) async throws -> DiffStats { DiffStats(additions: 0, deletions: 0) }
}

extension VCSProvider {
    func diff(for workspace: TempestWorkspace, contextLines: Int) async throws -> String {
        try await diff(for: workspace, contextLines: contextLines, scope: .currentChange)
    }
}
