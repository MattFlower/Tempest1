import Foundation

struct GitHubPRInfo {
    let number: Int
    let title: String
    let headRefName: String
    let url: String

    static func parse(from jsonString: String, number: Int) throws -> GitHubPRInfo {
        guard let data = jsonString.data(using: .utf8) else {
            throw TempestError.commandFailed(command: "gh", exitCode: 1, stderr: "Invalid UTF-8 output")
        }
        let decoded = try JSONDecoder().decode(GHPRResponse.self, from: data)
        return GitHubPRInfo(
            number: number,
            title: decoded.title,
            headRefName: decoded.headRefName,
            url: decoded.url
        )
    }

    var workspaceName: String {
        let slug = title
            .lowercased()
            .replacing(/[^a-z0-9]+/, with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let prefix = "pr-\(number)-"
        let maxSlugLen = 50 - prefix.count
        let truncated = String(slug.prefix(maxSlugLen))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return prefix + truncated
    }
}

private struct GHPRResponse: Decodable {
    let title: String
    let headRefName: String
    let url: String
}
