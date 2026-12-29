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
struct AgentLineCursor: Codable, Equatable, Sendable {
    /// Bytes read at a time, so a large log never sits in memory whole.
    static let chunkSize = 4 << 20

    enum Outcome: Equatable {
        case unreadable
        /// Every complete line up to the end was read.
        case reachedEnd
        /// `maxBytes` were read; more follows.
        case stoppedEarly
    }

    private(set) var offset: UInt64 = 0

    /// Reads what was appended since the last call and hands each complete line to `body`.
    /// A file that got shorter is read again from the start (`reset` is called first).
    mutating func readNewLines(at url: URL, reset: () -> Void, _ body: (Data) -> Void) -> Bool {
        readNewLineBytes(at: url, reset: reset) { body(Data($0)) } != .unreadable
    }

    /// Like `readNewLines`, without copying: each line's bytes are only valid during `body`.
    /// The file is read in chunks of `chunkSize` and lines are found with `memchr`, so
    /// lines that `body` skips cost little more than reading them. A line that is still
    /// being written (no newline yet) is left for the next call. Stops at a line end once
    /// `maxBytes` were read, so a large file can be read over several calls.
    @discardableResult
    mutating func readNewLineBytes(
        at url: URL, chunkSize: Int = Self.chunkSize, maxBytes: UInt64 = .max,
        reset: () -> Void, _ body: (UnsafeRawBufferPointer) -> Void
    ) -> Outcome {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unreadable }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return .unreadable }
        if size < offset {
            offset = 0
            reset()
        }
        guard size > offset else { return .reachedEnd }
        do { try handle.seek(toOffset: offset) } catch { return .unreadable }
        let start = offset
        var remaining = size - offset
        // Bytes after the last newline, carried into the next chunk.
        var pending = Data()
        while remaining > 0 {
            if offset - start >= maxBytes { return .stoppedEarly }
            let chunk: Data
            do {
                chunk = try autoreleasepool { try handle.read(upToCount: Int(min(UInt64(max(1, chunkSize)), remaining))) } ?? Data()
            } catch {
                return .unreadable
            }
            guard !chunk.isEmpty else { break }
            remaining -= UInt64(chunk.count)
            if pending.isEmpty { pending = chunk } else { pending.append(chunk) }
            let consumed = pending.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                var start = 0
                while start < raw.count, let newline = memchr(base + start, 0x0A, raw.count - start) {
                    let end = base.distance(to: UnsafeRawPointer(newline))
                    if end > start {
                        autoreleasepool { body(UnsafeRawBufferPointer(start: base + start, count: end - start)) }
                    }
                    start = end + 1
                }
                return start
            }
            offset += UInt64(consumed)
            pending = consumed == pending.count ? Data() : pending.subdata(in: pending.startIndex + consumed..<pending.endIndex)
        }
        return .reachedEnd
    }
}
