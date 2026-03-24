import Foundation

@MainActor @Observable
final class SessionActivityTracker {
    private var sessions: [pid_t: ActivityState] = [:]
    private var sessionCWDs: [pid_t: String] = [:]
    private var cleanupTimer: Timer?

    func handleEvent(_ event: HookEvent) {
        if event.eventType == "session_end" {
            sessions.removeValue(forKey: event.pid)
            sessionCWDs.removeValue(forKey: event.pid)
            return
        }
        sessions[event.pid] = ActivityState.from(eventType: event.eventType)
        if let cwd = event.cwd {
            sessionCWDs[event.pid] = cwd
        }
    }

    func activityState(for pid: pid_t) -> ActivityState? {
        sessions[pid]
    }

    func removeSession(pid: pid_t) {
        sessions.removeValue(forKey: pid)
        sessionCWDs.removeValue(forKey: pid)
    }

    /// Returns PIDs associated with a given working directory.
    func pids(forCWD cwd: String) -> [pid_t] {
        sessionCWDs.filter { $0.value == cwd }.map { $0.key }
    }

    /// Returns the most urgent state across the given PIDs, or nil if none are tracked.
    func aggregateState(for pids: [pid_t]) -> ActivityState? {
        pids.compactMap { sessions[$0] }.min()
    }

    // MARK: - Stale PID Cleanup

    func startCleanupTimer() {
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.cleanStaleSessions()
            }
        }
    }

    func stopCleanupTimer() {
        cleanupTimer?.invalidate()
        cleanupTimer = nil
    }

    private func cleanStaleSessions() {
        for pid in sessions.keys {
            if kill(pid, 0) != 0 {
                sessions.removeValue(forKey: pid)
                sessionCWDs.removeValue(forKey: pid)
            }
        }
    }
}
