//
//  AgentLogLocations.swift
//  Notchyard
//
//  Where the agents keep the local logs Notchyard may read, and the readers for Codex's
//  limit records and OpenCode's storage. Used by the helper; compiled into the app for tests.
//

import Foundation

/// Where each agent keeps the logs Notchyard may read.
enum AgentTranscriptLocation {
    static func roots(for agent: AgentHookAgent, home: String) -> [String] {
        switch agent {
        case .claude: [(home as NSString).appendingPathComponent(".claude/projects")]
        case .codex: [(home as NSString).appendingPathComponent(".codex/sessions"), (home as NSString).appendingPathComponent(".codex/archived_sessions")]
        }
    }

    /// The transcript at `path` when it is a `.jsonl` file inside the agent's own log folder
    /// (after resolving symlinks); nil for anything else.
    static func validatedTranscript(path: String, agent: AgentHookAgent, home: String) -> URL? {
        guard path.hasPrefix("/"), path.hasSuffix(".jsonl"), !path.contains("\0") else { return nil }
        let resolved = (path as NSString).resolvingSymlinksInPath
        let allowed = roots(for: agent, home: home).map { ($0 as NSString).resolvingSymlinksInPath + "/" }
        guard allowed.contains(where: { resolved.hasPrefix($0) }) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
        return URL(fileURLWithPath: resolved)
    }
}

extension AgentUsageSource {
    /// The log files of this source changed since `date`.
    func logFiles(home: String, modifiedSince date: Date) -> [URL] {
        let roots: [String]
        switch self {
        case .claude: roots = AgentTranscriptLocation.roots(for: .claude, home: home)
        case .codex: roots = AgentTranscriptLocation.roots(for: .codex, home: home)
        case .opencode: roots = [AgentOpenCodeStore.storage(home: home).appendingPathComponent("message").path]
        }
        let wanted = self == .opencode ? "json" : "jsonl"
        var files: [URL] = []
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator where url.pathExtension == wanted {
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard values?.isRegularFile == true, (values?.contentModificationDate ?? .distantPast) >= date else { continue }
                files.append(url)
            }
        }
        return files
    }
}

/// Codex writes its rate-limit state into each session file with the token counts.
enum AgentCodexLimits {
    static func read(home: String, now: Date = Date()) -> AgentLimitReport {
        let files = AgentUsageSource.codex.logFiles(home: home, modifiedSince: now.addingTimeInterval(-8 * 86_400))
            .sorted { modified($0) > modified($1) }
        guard !files.isEmpty else {
            return .unavailable(.codex, .noRecords, "Codex has written no sessions on this Mac in the last 8 days (~/.codex/sessions). Limits appear after a reply in Codex.")
        }
        var latest: (date: Date, windows: [AgentLimitWindow])?
        for url in files.prefix(20) {
            autoreleasepool {
                guard let handle = try? FileHandle(forReadingFrom: url) else { return }
                defer { try? handle.close() }
                guard let size = try? handle.seekToEnd() else { return }
                try? handle.seek(toOffset: size > 524_288 ? size - 524_288 : 0)
                guard let data = try? handle.readToEnd() else { return }
                for line in data.split(separator: 0x0A).reversed() where line.range(of: Data("rate_limits".utf8)) != nil {
                    guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                          let payload = object["payload"] as? [String: Any],
                          let limits = payload["rate_limits"] as? [String: Any],
                          let date = AgentUsageParser.date(object["timestamp"] as? String),
                          let windows = AgentLimitParser.codexWindows(limits, observedAt: date, now: now), !windows.isEmpty
                    else { continue }
                    if latest.map({ date > $0.date }) ?? true { latest = (date, windows) }
                    break
                }
            }
        }
        guard let latest else {
            return .unavailable(.codex, .noRecords, "Recent Codex sessions hold no limit records yet (they appear after a reply with a ChatGPT sign-in).")
        }
        return AgentLimitReport(provider: AgentLimitProvider.codex.rawValue, windows: latest.windows, observedAt: latest.date, source: .localRecords, unavailableReason: nil)
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
}

/// OpenCode's JSON storage (`~/.local/share/opencode/storage`): sessions and the token
/// counts of its assistant messages.
enum AgentOpenCodeStore {
    static func storage(home: String) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent(".local/share/opencode/storage", isDirectory: true)
    }

    static func usageEntry(messageFile url: URL) -> AgentUsageEntry? {
        guard let data = try? Data(contentsOf: url),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return usageEntry(object)
    }

    static func usageEntry(_ object: [String: Any]) -> AgentUsageEntry? {
        guard object["role"] as? String == "assistant",
              let tokens = object["tokens"] as? [String: Any],
              let created = ((object["time"] as? [String: Any])?["created"] as? NSNumber)?.doubleValue
        else { return nil }
        let cache = tokens["cache"] as? [String: Any]
        func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }
        let entry = AgentUsageEntry(
            date: Date(timeIntervalSince1970: created / 1000),
            model: object["modelID"] as? String ?? "unknown",
            input: int(tokens["input"]), output: int(tokens["output"]) + int(tokens["reasoning"]),
            cacheRead: int(cache?["read"]), cacheWrite: int(cache?["write"]),
            dedupeKey: object["id"] as? String
        )
        return entry.input + entry.output + entry.cacheRead + entry.cacheWrite > 0 ? entry : nil
    }

    static func recentSessions(home: String, limit: Int) -> [AgentDiscoveredSession] {
        let root = storage(home: home).appendingPathComponent("session", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        var sessions: [AgentDiscoveredSession] = []
        for case let url as URL in enumerator where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let session = session(object) else { continue }
            sessions.append(session)
        }
        return Array(sessions.sorted { $0.updatedAt > $1.updatedAt }.prefix(limit))
    }

    static func session(_ object: [String: Any]) -> AgentDiscoveredSession? {
        guard let id = object["id"] as? String,
              let time = object["time"] as? [String: Any],
              let updated = ((time["updated"] ?? time["created"]) as? NSNumber)?.doubleValue
        else { return nil }
        return AgentDiscoveredSession(
            provider: AgentUsageSource.opencode.rawValue, id: id,
            title: (object["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "OpenCode session",
            directory: object["directory"] as? String,
            updatedAt: Date(timeIntervalSince1970: updated / 1000)
        )
    }
}
