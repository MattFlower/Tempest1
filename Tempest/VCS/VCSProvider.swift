import Foundation

protocol VCSProvider: Sendable {
    func createWorkspace(name: String, at path: URL) async throws -> TempestWorkspace
    func listWorkspaceNames() async throws -> [String]
    func archiveWorkspace(_ workspace: TempestWorkspace) async throws
    func diff(for workspace: TempestWorkspace) async throws -> String
    func status(for workspace: TempestWorkspace) async throws -> String
}
