import Foundation

/// Activity state of a Claude Code session, ordered by urgency (most urgent = lowest raw value).
/// Conforms to Comparable so workspace-level aggregation is simply `states.min()`.
enum ActivityState: Int, Comparable, Sendable {
    case needsInput = 0
    case working = 1
    case idle = 2

    static func < (lhs: ActivityState, rhs: ActivityState) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    static func from(eventType: String) -> ActivityState {
        switch eventType {
        case "session_start", "user_prompt", "pre_tool_use":
            return .working
        case "permission_request", "permission_prompt":
            return .needsInput
        case "stop", "idle_prompt":
            return .idle
        default:
            return .working
        }
    }
}

/// A hook event received from the tempest-hook CLI binary over the Unix socket.
struct HookEvent: Codable, Sendable {
    let eventType: String
    let pid: pid_t
    let sessionID: String?
    let cwd: String?
    let transcriptPath: String?
    let toolName: String?

    enum CodingKeys: String, CodingKey {
        case eventType = "event_type"
        case pid
        case sessionID = "session_id"
        case cwd
        case transcriptPath = "transcript_path"
        case toolName = "tool_name"
    }
}
