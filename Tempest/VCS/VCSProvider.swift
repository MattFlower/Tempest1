import Foundation

enum VCSType {
    case jj, git
}

protocol VCSProvider: Sendable {
    var vcsType: VCSType { get }
    func createWorkspace(name: String, at path: URL, branch: String?, useExistingBranch: Bool) async throws -> TempestWorkspace
    func listWorkspaceNames() async throws -> [String]
    func archiveWorkspace(_ workspace: TempestWorkspace) async throws
    func diff(for workspace: TempestWorkspace, contextLines: Int) async throws -> String
    func status(for workspace: TempestWorkspace) async throws -> String
}
