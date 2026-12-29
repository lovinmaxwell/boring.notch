//
//  AgentUsage.swift
//  Notchyard
//
//  Token counts from the agents' own local logs, summed per day, agent and model. The
//  helper reads the logs and sends back only these numbers; the app adds the totals and
//  the cost estimate.
//

import Foundation

/// Where usage is read from.
enum AgentUsageSource: String, CaseIterable, Sendable, Codable {
    case claude
    case codex
    /// OpenCode's local storage (`~/.local/share/opencode/storage`).
    case opencode

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }
}

/// A recent session of an agent without hooks, from its local state.
struct AgentDiscoveredSession: Codable, Sendable, Equatable, Identifiable {
    var provider: String
    var id: String
    var title: String
    var directory: String?
    var updatedAt: Date
}

/// Tokens of one model on one day for one agent.
struct AgentUsageRecord: Codable, Sendable, Equatable {
    /// Local calendar day, `yyyy-MM-dd`.
    var day: String
    var agent: String
    var model: String
    /// Input tokens that were not read from the prompt cache.
    var input: Int = 0
    var output: Int = 0
    var cacheRead: Int = 0
    var cacheWrite: Int = 0
    var requests: Int = 0

    var total: Int { input + output + cacheRead + cacheWrite }

    mutating func add(_ entry: AgentUsageEntry) {
        input += entry.input
        output += entry.output
        cacheRead += entry.cacheRead
        cacheWrite += entry.cacheWrite
        requests += 1
    }
}

struct AgentUsageReport: Codable, Sendable, Equatable {
    var records: [AgentUsageRecord]
    var generatedAt: Date
    /// Log files that could not be read (permissions, partial writes).
    var unreadableFiles: Int
}

/// One model response's token counts, as read from a log line.
struct AgentUsageEntry: Sendable, Equatable {
    var date: Date
    var model: String
    var input: Int
    var output: Int
    var cacheRead: Int
    var cacheWrite: Int
    /// Identifies a response written more than once (streamed in parts, or copied into a
    /// resumed session's file), so it is counted once.
    var dedupeKey: String?
}

enum AgentUsageParser {
    private static let timestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainTimestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return timestampFormatter.date(from: text) ?? plainTimestampFormatter.date(from: text)
    }

    private static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }

    /// Cheap byte check before a line is parsed as JSON.
    static func mayHoldClaudeUsage(_ line: Data) -> Bool {
        line.range(of: Data("\"usage\"".utf8)) != nil && line.range(of: Data("\"assistant\"".utf8)) != nil
    }

    /// A Claude Code transcript line (`~/.claude/projects/*/*.jsonl`) with an assistant
    /// response's usage.
    static func claudeEntry(_ object: [String: Any]) -> AgentUsageEntry? {
        guard object["type"] as? String == "assistant",
              let message = object["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let date = date(object["timestamp"] as? String)
        else { return nil }
        let model = message["model"] as? String ?? "unknown"
        // Placeholder messages Claude Code writes itself (errors, interruptions).
        guard model != "<synthetic>" else { return nil }
        let entry = AgentUsageEntry(
            date: date, model: model,
            input: int(usage["input_tokens"]), output: int(usage["output_tokens"]),
            cacheRead: int(usage["cache_read_input_tokens"]), cacheWrite: int(usage["cache_creation_input_tokens"]),
            dedupeKey: (message["id"] as? String).map { "\($0):\(object["requestId"] as? String ?? "")" }
        )
        return entry.input + entry.output + entry.cacheRead + entry.cacheWrite > 0 ? entry : nil
    }

    /// Reads a Codex session file (`~/.codex/sessions/**/rollout-*.jsonl`) line by line.
    /// Codex writes running totals (`total_token_usage`) with each `token_count` event; each
    /// increase is one response. The model comes from the latest `turn_context`.
    struct CodexReader {
        private(set) var model = "codex"
        private var lastTotals: [Int]?
        private(set) var entries: [AgentUsageEntry] = []
        private(set) var rateLimits: (date: Date, windows: [AgentLimitWindow])?
        private(set) var lastContextTokens: Int?
        private(set) var contextWindow: Int?

        mutating func read(_ object: [String: Any]) {
            guard let payload = object["payload"] as? [String: Any] else { return }
            switch object["type"] as? String {
            case "turn_context":
                if let model = payload["model"] as? String, !model.isEmpty { self.model = model }
            case "event_msg" where payload["type"] as? String == "token_count":
                guard let date = AgentUsageParser.date(object["timestamp"] as? String) else { return }
                if let limits = payload["rate_limits"] as? [String: Any],
                   let windows = AgentLimitParser.codexWindows(limits, observedAt: date), !windows.isEmpty {
                    rateLimits = (date, windows)
                }
                guard let info = payload["info"] as? [String: Any] else { return }
                if let window = (info["model_context_window"] as? NSNumber)?.intValue { contextWindow = window }
                if let last = info["last_token_usage"] as? [String: Any] {
                    lastContextTokens = AgentUsageParser.int(last["input_tokens"])
                }
                if let total = info["total_token_usage"] as? [String: Any] {
                    let totals = Self.counts(total)
                    defer { lastTotals = totals }
                    guard let previous = lastTotals else {
                        append(totals, date: date)
                        return
                    }
                    let delta = zip(totals, previous).map { $0 - $1 }
                    // A lower total means a new process restarted the count.
                    if delta.contains(where: { $0 < 0 }) {
                        append(totals, date: date)
                    } else if delta.contains(where: { $0 > 0 }) {
                        append(delta, date: date)
                    }
                } else if let last = info["last_token_usage"] as? [String: Any] {
                    append(Self.counts(last), date: date)
                }
            default:
                break
            }
        }

        /// [uncached input, output, cached input]. Codex's input count includes cached input.
        private static func counts(_ usage: [String: Any]) -> [Int] {
            let input = AgentUsageParser.int(usage["input_tokens"])
            let cached = AgentUsageParser.int(usage["cached_input_tokens"])
            return [max(0, input - cached), AgentUsageParser.int(usage["output_tokens"]), cached]
        }

        private mutating func append(_ counts: [Int], date: Date) {
            guard counts.contains(where: { $0 > 0 }) else { return }
            entries.append(AgentUsageEntry(
                date: date, model: model, input: counts[0], output: counts[1], cacheRead: counts[2], cacheWrite: 0, dedupeKey: nil
            ))
        }
    }
}

enum AgentUsageAggregator {
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Sums entries per day, agent and model; an entry whose `dedupeKey` was already seen is
    /// skipped. Entries before `since` are left out.
    static func aggregate(
        _ batches: [(agent: String, entries: [AgentUsageEntry])], since: Date?, calendar: Calendar
    ) -> [AgentUsageRecord] {
        var seen = Set<String>()
        var records: [String: AgentUsageRecord] = [:]
        for batch in batches {
            for entry in batch.entries {
                if let since, entry.date < since { continue }
                if let key = entry.dedupeKey, !seen.insert("\(batch.agent):\(key)").inserted { continue }
                let day = dayKey(entry.date, calendar: calendar)
                let id = "\(day)|\(batch.agent)|\(entry.model)"
                records[id, default: AgentUsageRecord(day: day, agent: batch.agent, model: entry.model)].add(entry)
            }
        }
        return records.values.sorted { ($0.day, $0.agent, $0.model) < ($1.day, $1.agent, $1.model) }
    }
}

