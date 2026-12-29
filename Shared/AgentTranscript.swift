//
//  AgentTranscript.swift
//  Notchyard
//
//  Numbers from one session's transcript: model, tokens, context use and timing. The
//  helper reads the transcript and returns only this summary.
//

import Foundation

struct AgentTranscriptSummary: Codable, Sendable, Equatable {
    var model: String?
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0
    var responses = 0
    /// Tokens the model saw at the latest response (the conversation's current size).
    var contextTokens: Int?
    /// The model's context window, when the transcript states it (Codex).
    var contextWindow: Int?
    var firstActivity: Date?
    var lastActivity: Date?

    var totalTokens: Int { input + output + cacheRead + cacheWrite }

    /// Output tokens per minute of the session's span, once it spans a minute.
    var outputPerMinute: Double? {
        guard let first = firstActivity, let last = lastActivity else { return nil }
        let minutes = last.timeIntervalSince(first) / 60
        return minutes >= 1 ? Double(output) / minutes : nil
    }
}

/// Builds a summary line by line, so the helper can continue where it stopped when the
/// transcript grows.
struct AgentTranscriptReader {
    let agent: AgentHookAgent
    private(set) var summary = AgentTranscriptSummary()
    private var seenResponses = Set<String>()
    private var codex = AgentUsageParser.CodexReader()

    init(agent: AgentHookAgent) {
        self.agent = agent
    }

    mutating func read(line: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
        if let date = AgentUsageParser.date(object["timestamp"] as? String) {
            if summary.firstActivity == nil || date < summary.firstActivity! { summary.firstActivity = date }
            if summary.lastActivity == nil || date > summary.lastActivity! { summary.lastActivity = date }
        }
        switch agent {
        case .claude:
            guard AgentUsageParser.mayHoldClaudeUsage(line), let entry = AgentUsageParser.claudeEntry(object) else { return }
            if let key = entry.dedupeKey, !seenResponses.insert(key).inserted { return }
            add(entry)
            summary.contextTokens = entry.input + entry.cacheRead + entry.cacheWrite
        case .codex:
            let before = codex.entries.count
            codex.read(object)
            for entry in codex.entries.dropFirst(before) { add(entry) }
            if let tokens = codex.lastContextTokens { summary.contextTokens = tokens }
            if let window = codex.contextWindow { summary.contextWindow = window }
            if codex.model != "codex" { summary.model = codex.model }
        }
    }

    private mutating func add(_ entry: AgentUsageEntry) {
        summary.input += entry.input
        summary.output += entry.output
        summary.cacheRead += entry.cacheRead
        summary.cacheWrite += entry.cacheWrite
        summary.responses += 1
        if agent == .claude { summary.model = entry.model }
    }
}

/// Splits a growing file into complete lines, remembering where it stopped.
struct AgentLineCursor {
    private(set) var offset: UInt64 = 0

    /// Reads what was appended since the last call and hands each complete line to `body`.
    /// A file that got shorter is read again from the start (`reset` is called first).
    mutating func readNewLines(at url: URL, reset: () -> Void, _ body: (Data) -> Void) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return false }
        if size < offset {
            offset = 0
            reset()
        }
        guard size > offset else { return true }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.read(upToCount: Int(size - offset)) else { return false }
        var start = data.startIndex
        var consumed = 0
        while let newline = data[start...].firstIndex(of: 0x0A) {
            let line = data[start..<newline]
            if !line.isEmpty { autoreleasepool { body(Data(line)) } }
            start = data.index(after: newline)
            consumed = start - data.startIndex
        }
        offset += UInt64(consumed)
        return true
    }
}
