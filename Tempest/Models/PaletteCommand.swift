import Foundation

enum CommandOpenMode {
    case tab
    case paneLeft
    case paneRight
}

struct PaletteCommand: Identifiable {
    let id: String
    let label: String
    let shortcutHint: String?
    let canOpenAsPane: Bool
    let action: @MainActor (CommandOpenMode) -> Void

    init(id: String, label: String, shortcutHint: String? = nil,
         canOpenAsPane: Bool = false,
         action: @escaping @MainActor (CommandOpenMode) -> Void) {
        self.id = id
        self.label = label
        self.shortcutHint = shortcutHint
        self.canOpenAsPane = canOpenAsPane
        self.action = action
    }
}

struct FuzzyMatchResult {
    let indices: [Int]
    let score: Int
}

func fuzzyMatch(query: String, in label: String) -> FuzzyMatchResult? {
    if query.isEmpty {
        return FuzzyMatchResult(indices: [], score: 0)
    }

    let queryChars = Array(query.lowercased())
    let labelChars = Array(label.lowercased())
    let labelOriginal = Array(label)

    var matchedIndices: [Int] = []
    var queryIndex = 0
    var labelIndex = 0

    while queryIndex < queryChars.count && labelIndex < labelChars.count {
        if queryChars[queryIndex] == labelChars[labelIndex] {
            matchedIndices.append(labelIndex)
            queryIndex += 1
        }
        labelIndex += 1
    }

    guard queryIndex == queryChars.count else { return nil }

    var score = 0

    // Prefix bonus
    if let first = matchedIndices.first, first == 0 {
        score += 100
    }

    // Word boundary bonus
    for idx in matchedIndices {
        if idx == 0 || labelOriginal[idx - 1] == " " || labelOriginal[idx - 1] == "-" ||
           (labelOriginal[idx - 1].isLowercase && labelOriginal[idx].isUppercase) {
            score += 30
        }
    }

    // Consecutive bonus
    for i in 1..<matchedIndices.count {
        if matchedIndices[i] == matchedIndices[i - 1] + 1 {
            score += 20
        }
    }

    // Shorter label bonus
    score += max(0, 50 - labelChars.count)

    return FuzzyMatchResult(indices: matchedIndices, score: score)
}
