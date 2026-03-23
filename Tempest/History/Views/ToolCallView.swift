import SwiftUI

struct ToolCallView: View {
    let toolCall: ToolCallInfo

    @State private var isExpanded = false

    /// Tools that should be completely hidden from the viewer
    static let hiddenTools: Set<String> = ["ToolSearch"]

    /// Whether to show the summary inline on the collapsed header line
    private var showInlineSummary: Bool {
        switch toolCall.name {
        case "TaskUpdate":
            return false
        case "TaskCreate":
            return true  // shows subject
        default:
            return toolCall.inputParamCount <= 1
        }
    }

    /// Format the summary for display — special-case certain tools
    private var displaySummary: String {
        if toolCall.name == "Skill" {
            if let fullInput = toolCall.fullInput,
               let data = fullInput.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let skillName = json["skill"] as? String {
                return skillName
            }
            let summary = toolCall.inputSummary
            if summary.hasPrefix("Skill ") {
                return String(summary.dropFirst(6))
            }
            return summary
        }
        if toolCall.name == "TaskCreate" {
            // Show subject on the collapsed line
            if let fullInput = toolCall.fullInput,
               let data = fullInput.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let subject = json["subject"] as? String {
                return subject
            }
        }
        return toolCall.inputSummary
    }

    /// Keys to exclude from expanded param display because they're already shown inline
    private var excludedParamKeys: Set<String> {
        switch toolCall.name {
        case "Skill": return ["skill"]
        case "TaskCreate": return ["subject"]
        default: return []
        }
    }

    /// Parse the fullInput JSON into key-value pairs for structured display
    private var parsedParams: [(key: String, value: String)]? {
        guard let fullInput = toolCall.fullInput,
              let data = fullInput.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let excluded = excludedParamKeys
        return json.keys.sorted().compactMap { key in
            if excluded.contains(key) { return nil }
            guard let value = json[key] else { return nil }
            if let str = value as? String {
                return (key: key, value: str)
            } else if let num = value as? NSNumber {
                return (key: key, value: num.stringValue)
            } else if let bool = value as? Bool {
                return (key: key, value: bool ? "true" : "false")
            } else {
                if let jsonData = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
                   let jsonStr = String(data: jsonData, encoding: .utf8) {
                    return (key: key, value: jsonStr)
                }
                return (key: key, value: String(describing: value))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header row (always visible)
            Button(action: { isExpanded.toggle() }) {
                HStack(spacing: 6) {
                    Text(isExpanded ? "▼" : "▶")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(toolCall.name)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                    if showInlineSummary {
                        Text(displaySummary)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            // Expanded detail
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    // Structured parameter display
                    if let params = parsedParams, !params.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(params, id: \.key) { param in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(param.key)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Text(param.value)
                                        .font(.system(size: 12, design: .monospaced))
                                        .textSelection(.enabled)
                                        .lineLimit(param.value.count > 200 ? 6 : nil)
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.04))
                        .cornerRadius(4)
                        .padding(.horizontal, 10)
                    } else if let fullInput = toolCall.fullInput {
                        // Fallback: raw JSON display
                        Text(fullInput)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.04))
                            .cornerRadius(4)
                            .padding(.horizontal, 10)
                    }

                    if let output = toolCall.output {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("OUTPUT")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                            Text(output)
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.white.opacity(0.04))
                                .cornerRadius(4)
                                .padding(.horizontal, 10)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .background(Color.white.opacity(0.05))
        .cornerRadius(4)
    }
}
