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
    /// False while log files are still waiting to be read; `records` then covers only the
    /// files read so far (the most recently changed first).
    var complete = true
    var filesRead = 0
    var filesTotal = 0
}

/// One model response's token counts, as read from a log line.
struct AgentUsageEntry: Codable, Sendable, Equatable {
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
        return utcDate(text) ?? timestampFormatter.date(from: text) ?? plainTimestampFormatter.date(from: text)
    }

    /// `2026-12-29T10:00:00Z` or `2026-12-29T10:00:00.123Z`, the form the agents write, read
    /// without a date formatter (formatters are slow when called for every log line).
    /// Nil for anything else.
    static func utcDate(_ text: String) -> Date? {
        let bytes = Array(text.utf8)
        guard bytes.count >= 20, bytes.count <= 30, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-"),
              bytes[10] == UInt8(ascii: "T"), bytes[13] == UInt8(ascii: ":"), bytes[16] == UInt8(ascii: ":"),
              bytes[bytes.count - 1] == UInt8(ascii: "Z") else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for index in range {
                let digit = Int(bytes[index]) - 48
                guard (0...9).contains(digit) else { return nil }
                value = value * 10 + digit
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              let hour = number(11..<13), let minute = number(14..<16), let second = number(17..<19),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 60 else { return nil }
        var fraction = 0.0
        if bytes.count > 20 {
            guard bytes[19] == UInt8(ascii: "."), bytes.count > 21, let digits = number(20..<(bytes.count - 1)) else { return nil }
            fraction = Double(digits) / pow(10, Double(bytes.count - 21))
        }
        // Days since 1970-01-01 in the proleptic Gregorian calendar.
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = shiftedYear / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3_600 + minute * 60 + second) + fraction)
    }

    private static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }

    private static let usageKey = Array("\"usage\"".utf8)
    private static let assistantKey = Array("\"assistant\"".utf8)
    private static let tokenCountKey = Array("\"token_count\"".utf8)
    private static let turnContextKey = Array("\"turn_context\"".utf8)

    private static func contains(_ line: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = line.baseAddress else { return false }
        return needle.withUnsafeBytes { memmem(base, line.count, $0.baseAddress, $0.count) != nil }
    }

    /// Cheap byte check before a line is parsed as JSON.
    static func mayHoldClaudeUsage(_ line: UnsafeRawBufferPointer) -> Bool {
        contains(line, usageKey) && contains(line, assistantKey)
    }

    static func mayHoldClaudeUsage(_ line: Data) -> Bool {
        line.withUnsafeBytes { mayHoldClaudeUsage($0) }
    }

    /// Cheap byte check for the Codex lines `CodexReader` uses.
    static func mayHoldCodexUsage(_ line: UnsafeRawBufferPointer) -> Bool {
        contains(line, tokenCountKey) || contains(line, turnContextKey)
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
        /// The running totals seen last; with `model`, what a reader needs to continue a file.
        private(set) var lastTotals: [Int]?
        private(set) var entries: [AgentUsageEntry] = []
        private(set) var rateLimits: (date: Date, windows: [AgentLimitWindow])?
        private(set) var lastContextTokens: Int?
        private(set) var contextWindow: Int?

        init() {}

        /// Continues a file whose earlier lines were read before.
        init(model: String?, lastTotals: [Int]?) {
            if let model { self.model = model }
            self.lastTotals = lastTotals
        }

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
        // Every time zone is a whole number of quarter hours from UTC, so all instants in one
        // UTC quarter hour fall on the same local day; looking the day up once per quarter
        // hour saves a calendar call per entry.
        var days: [Int: String] = [:]
        for batch in batches {
            for entry in batch.entries {
                if let since, entry.date < since { continue }
                if let key = entry.dedupeKey, !seen.insert("\(batch.agent):\(key)").inserted { continue }
                let quarter = Int((entry.date.timeIntervalSince1970 / 900).rounded(.down))
                let day: String
                if let known = days[quarter] {
                    day = known
                } else {
                    day = dayKey(entry.date, calendar: calendar)
                    days[quarter] = day
                }
                let id = "\(day)|\(batch.agent)|\(entry.model)"
                records[id, default: AgentUsageRecord(day: day, agent: batch.agent, model: entry.model)].add(entry)
            }
        }
        return records.values.sorted { ($0.day, $0.agent, $0.model) < ($1.day, $1.agent, $1.model) }
    }
}

