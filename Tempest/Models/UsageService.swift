import Foundation
import SwiftUI

// MARK: - Environment Key

private struct UsageServiceKey: EnvironmentKey {
    static let defaultValue: UsageService? = nil
}

extension EnvironmentValues {
    var usageService: UsageService? {
        get { self[UsageServiceKey.self] }
        set { self[UsageServiceKey.self] = newValue }
    }
}

// MARK: - Parsed Response

struct UsageParseResult: Sendable {
    let dailyTotals: UsageData?
    let projectBreakdowns: [String: UsageData]
}

// MARK: - Service

@Observable
@MainActor
final class UsageService {
    var dailyTotals: UsageData?
    var projectBreakdowns: [String: UsageData] = [:]
    var lastUpdated: Date?
    var isStale: Bool = false

    private var timer: Timer?
    private static let interval: TimeInterval = 300 // 5 minutes

    init() {
        fetch()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.fetch()
            }
        }
        timer?.tolerance = 30 // energy efficiency
    }

    deinit {
        // Timer must be invalidated; use assumeIsolated since deinit
        // of a @MainActor class always runs on the main actor.
        MainActor.assumeIsolated {
            timer?.invalidate()
        }
    }

    func fetch() {
        Task {
            do {
                let data = try await Self.runCCUsage()
                let result = try Self.parseResponse(data)
                // Compute daily totals by summing all project breakdowns
                if !result.projectBreakdowns.isEmpty {
                    var totalIn = 0, totalOut = 0, totalCache = 0
                    var totalCost = 0.0
                    for (_, usage) in result.projectBreakdowns {
                        totalIn += usage.inputTokens
                        totalOut += usage.outputTokens
                        totalCache += usage.cacheReadTokens
                        totalCost += usage.totalCost
                    }
                    self.dailyTotals = UsageData(
                        inputTokens: totalIn,
                        outputTokens: totalOut,
                        cacheReadTokens: totalCache,
                        totalCost: totalCost
                    )
                } else if let totals = result.dailyTotals {
                    self.dailyTotals = totals
                }
                self.projectBreakdowns = result.projectBreakdowns
                self.lastUpdated = Date()
                self.isStale = false
            } catch {
                self.isStale = true
            }
        }
    }

    // MARK: - Process Execution

    nonisolated private static func runCCUsage() async throws -> Data {
        let today = Self.todayString()
        let command = "npx ccusage@latest daily --json --since \(today) --instances"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", command]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe() // discard stderr

        try process.run()

        // Timeout after 10 seconds
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning && Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000) // 100ms
        }
        if process.isRunning {
            process.terminate()
            throw UsageServiceError.timeout
        }

        return pipe.fileHandleForReading.readDataToEndOfFile()
    }

    nonisolated static func todayString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: Date())
    }

    // MARK: - JSON Parsing

    nonisolated static func parseResponse(_ data: Data) throws -> UsageParseResult {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UsageServiceError.invalidJSON
        }

        // Parse totals (from non-instances response)
        var dailyTotals: UsageData? = nil
        if let totals = json["totals"] as? [String: Any] {
            dailyTotals = parseUsageDict(totals)
        }

        // Parse per-project breakdowns (from --instances response)
        var projectBreakdowns: [String: UsageData] = [:]
        if let projects = json["projects"] as? [String: Any] {
            for (slug, value) in projects {
                guard let entries = value as? [[String: Any]],
                      let first = entries.first else { continue }
                if let usage = parseUsageDict(first) {
                    projectBreakdowns[slug] = usage
                }
            }
        }

        return UsageParseResult(
            dailyTotals: dailyTotals,
            projectBreakdowns: projectBreakdowns
        )
    }

    nonisolated private static func parseUsageDict(_ dict: [String: Any]) -> UsageData? {
        guard let input = dict["inputTokens"] as? Int,
              let output = dict["outputTokens"] as? Int,
              let cacheRead = dict["cacheReadTokens"] as? Int,
              let cost = dict["totalCost"] as? Double else {
            return nil
        }
        return UsageData(
            inputTokens: input,
            outputTokens: output,
            cacheReadTokens: cacheRead,
            totalCost: cost
        )
    }
}

enum UsageServiceError: Error {
    case timeout
    case invalidJSON
}
