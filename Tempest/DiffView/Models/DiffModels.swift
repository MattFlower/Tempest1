import Foundation

struct DiffSet: Sendable {
    let files: [FileDiff]
    let timestamp: Date
}

struct FileDiff: Identifiable, Sendable {
    let id: String
    let path: String
    let status: FileChangeStatus
    let hunks: [Hunk]
    let rawDiff: String

    init(path: String, status: FileChangeStatus, hunks: [Hunk], rawDiff: String) {
        self.id = path
        self.path = path
        self.status = status
        self.hunks = hunks
        self.rawDiff = rawDiff
    }

    var addedLines: Int {
        hunks.flatMap(\.lines).filter { $0.type == .addition }.count
    }

    var deletedLines: Int {
        hunks.flatMap(\.lines).filter { $0.type == .deletion }.count
    }

    var fileName: String {
        (path as NSString).lastPathComponent
    }
}

enum FileChangeStatus: Sendable, Equatable {
    case modified
    case added
    case deleted
    case renamed(from: String)

    var label: String {
        switch self {
        case .modified: return "M"
        case .added: return "A"
        case .deleted: return "D"
        case .renamed: return "R"
        }
    }
}

struct Hunk: Identifiable, Sendable {
    let id: UUID
    let header: String
    let lines: [DiffLine]

    init(header: String, lines: [DiffLine]) {
        self.id = UUID()
        self.header = header
        self.lines = lines
    }
}

struct DiffLine: Sendable {
    let type: LineType
    let content: String
    let oldLineNumber: Int?
    let newLineNumber: Int?
}

enum LineType: Sendable {
    case context
    case addition
    case deletion
}

enum DiffScope: Sendable, Equatable {
    case currentChange
    case sinceTrunk
    case singleCommit(ref: String)

    var label: String {
        switch self {
        case .currentChange: return "Current Change"
        case .sinceTrunk: return "Since Trunk"
        case .singleCommit(let ref):
            let truncated = ref.count > 5 ? String(ref.prefix(5)) + "…" : ref
            return "Commit: \(truncated)"
        }
    }
}

enum DiffDisplayMode: Sendable {
    case unified
    case sideBySide

    var outputFormat: String {
        switch self {
        case .unified: return "line-by-line"
        case .sideBySide: return "side-by-side"
        }
    }
}
