//
//  AgentUsageScanner.swift
//  Notchyard
//
//  Reads token usage from the agents' local logs file by file. It continues each file
//  where it stopped and keeps what it read on disk, so a later read, also after a restart,
//  only reads what was appended. Each call reads for a time budget and reports what it
//  has so far, most recently changed files first, so the newest days show up at once and
//  reading stops when the caller stops asking. Used by the helper, from one queue.
//

import Foundation

final class AgentUsageScanner {
    /// What is kept for one log file.
    struct FileState: Codable, Equatable {
        var size: UInt64
        var modified: Date?
        var cursor = AgentLineCursor()
        var entries: [AgentUsageEntry] = []
        /// Codex: the model and running totals to continue the file from.
        var codexModel: String?
        var codexTotals: [Int]?
        /// The file could not be opened; it is tried again once it changes.
        var unreadable = false
    }

    private struct Stored: Codable {
        static let currentVersion = 1
        var version: Int
        var files: [String: FileState]
    }

    private struct LogFile {
        var key: String
        var kind: AgentUsageSource
        var url: URL
        var size: UInt64
        var modified: Date?
    }

    /// Usage older than this is not read.
    static let horizon: TimeInterval = 400 * 86_400
    /// A partial read is written to disk at most this often.
    private static let partialSaveInterval: TimeInterval = 10
    /// A large file is read this much at a time, so a slice ends on time.
    private static let piece: UInt64 = 16 << 20

    private let home: String
    private let cacheURL: URL?
    private var files: [String: FileState] = [:]
    private var unsaved = false
    private var lastSave = Date.distantPast
    /// The pass in progress: the files listed when it started, and those still to read.
    private var pass: (sources: Set<AgentUsageSource>, since: Date, live: [LogFile], queue: [LogFile])?

    /// `cacheURL` is where the results are kept between runs; nil keeps them in memory only.
    init(home: String, cacheURL: URL?) {
        self.home = home
        self.cacheURL = cacheURL
        if let cacheURL, let data = try? Data(contentsOf: cacheURL),
           let stored = try? PropertyListDecoder().decode(Stored.self, from: data),
           stored.version == Stored.currentVersion {
            files = stored.files
        }
    }

    /// Reads new and changed log files of `sources`, most recently changed first, until
    /// `budget` seconds have passed (always at least one file), and reports the usage of
    /// every file read so far.
    func report(sources: Set<AgentUsageSource>, budget: TimeInterval, now: Date = Date(), calendar: Calendar = .current) -> AgentUsageReport {
        let started = ProcessInfo.processInfo.systemUptime
        // A new pass lists the files once; the calls that continue it reuse that list.
        var current: (sources: Set<AgentUsageSource>, since: Date, live: [LogFile], queue: [LogFile])
        if let pass, pass.sources == sources, !pass.queue.isEmpty {
            current = pass
        } else {
            current = startPass(sources: sources, since: now.addingTimeInterval(-Self.horizon))
        }

        var worked = false
        while let file = current.queue.first {
            if worked, ProcessInfo.processInfo.systemUptime - started >= budget { break }
            worked = true
            unsaved = true
            if read(file, maxBytes: Self.piece) { current.queue.removeFirst() }
        }
        pass = current

        let batches = current.live.compactMap { file in files[file.key].map { (agent: file.kind.rawValue, entries: $0.entries) } }
        let report = AgentUsageReport(
            records: AgentUsageAggregator.aggregate(batches, since: current.since, calendar: calendar),
            generatedAt: now,
            unreadableFiles: current.live.filter { files[$0.key]?.unreadable == true }.count,
            complete: current.queue.isEmpty,
            filesRead: current.live.count - current.queue.count,
            filesTotal: current.live.count
        )
        let complete = current.queue.isEmpty
        if unsaved, complete || Date().timeIntervalSince(lastSave) >= Self.partialSaveInterval {
            save()
        }
        return report
    }

    /// Forgets everything read, on disk too.
    func forget() {
        files = [:]
        unsaved = false
        if let cacheURL { try? FileManager.default.removeItem(at: cacheURL) }
    }

    // MARK: - Reading

    /// Lists the files, forgets the ones that are gone, and queues the new and changed ones,
    /// most recently changed first.
    private func startPass(sources: Set<AgentUsageSource>, since: Date)
        -> (sources: Set<AgentUsageSource>, since: Date, live: [LogFile], queue: [LogFile]) {
        let live = logFiles(sources: sources, since: since)
        let liveKeys = Set(live.map(\.key))
        let prefixes = sources.map { "\($0.rawValue)|" }
        let before = files.count
        files = files.filter { key, _ in liveKeys.contains(key) || !prefixes.contains { key.hasPrefix($0) } }
        if files.count != before { unsaved = true }
        let queue = live
            .filter { file in files[file.key].map { $0.size != file.size || $0.modified != file.modified } ?? true }
            .sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        return (sources, since, live, queue)
    }

    private func logFiles(sources: Set<AgentUsageSource>, since: Date) -> [LogFile] {
        var result: [LogFile] = []
        for kind in AgentUsageSource.allCases where sources.contains(kind) {
            for url in kind.logFiles(home: home, modifiedSince: since) {
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                result.append(LogFile(
                    key: "\(kind.rawValue)|\(url.path)", kind: kind, url: url,
                    size: UInt64(max(0, values?.fileSize ?? 0)), modified: values?.contentModificationDate
                ))
            }
        }
        return result
    }

    /// Reads up to `maxBytes` more of `file`. True once the file is done (read to its end,
    /// or unreadable); its size and date are recorded only then, so a file left halfway
    /// is continued by the next call, also after a restart.
    private func read(_ file: LogFile, maxBytes: UInt64) -> Bool {
        var state = files[file.key] ?? FileState(size: 0, modified: nil)
        var cursor = state.cursor
        var entries = state.entries
        var outcome = AgentLineCursor.Outcome.reachedEnd
        switch file.kind {
        case .opencode:
            // One message per file; read whole whenever it changes.
            cursor = AgentLineCursor()
            entries = AgentOpenCodeStore.usageEntry(messageFile: file.url).map { [$0] } ?? []
        case .claude:
            outcome = cursor.readNewLineBytes(at: file.url, maxBytes: maxBytes, reset: { entries = [] }) { line in
                guard AgentUsageParser.mayHoldClaudeUsage(line),
                      let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                      let entry = AgentUsageParser.claudeEntry(object) else { return }
                entries.append(entry)
            }
        case .codex:
            var reader = AgentUsageParser.CodexReader(model: state.codexModel, lastTotals: state.codexTotals)
            outcome = cursor.readNewLineBytes(at: file.url, maxBytes: maxBytes, reset: {
                entries = []
                reader = AgentUsageParser.CodexReader()
            }) { line in
                guard AgentUsageParser.mayHoldCodexUsage(line),
                      let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { return }
                reader.read(object)
            }
            entries.append(contentsOf: reader.entries)
            state.codexModel = reader.model
            state.codexTotals = reader.lastTotals
        }
        state.cursor = cursor
        state.entries = entries
        state.unreadable = outcome == .unreadable
        let done = outcome != .stoppedEarly
        if done {
            state.size = file.size
            state.modified = file.modified
        }
        files[file.key] = state
        return done
    }

    private func save() {
        unsaved = false
        lastSave = Date()
        guard let cacheURL else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(Stored(version: Stored.currentVersion, files: files)) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: [.atomic])
    }
}
