//
//  AgentsDataHelper.swift
//  BoringNotchXPCHelper
//
//  Reads the agents' local logs for usage, session summaries and limits, and returns
//  numbers only. Called only while the user has switched the matching option on.
//

import Foundation

/// Per-file reading state kept between calls, so only appended lines are read again.
private final class AgentsLogCache: @unchecked Sendable {
    struct UsageFile {
        var cursor = AgentLineCursor()
        var entries: [AgentUsageEntry] = []
        var codex = AgentUsageParser.CodexReader()
        /// For whole-file sources (OpenCode's one-message files).
        var modified: Date?
    }

    struct TranscriptFile {
        var cursor = AgentLineCursor()
        var reader: AgentTranscriptReader
    }

    var usage: [String: UsageFile] = [:]
    var transcripts: [String: TranscriptFile] = [:]
}

extension BoringNotchXPCHelper {
    private static let agentsDataQueue = DispatchQueue(label: "BoringNotchXPCHelper.agents.data", qos: .utility)
    private static let agentsLogCache = AgentsLogCache()
    /// Usage older than this is not read.
    private static let usageHorizon: TimeInterval = 400 * 86_400

    // MARK: - Usage

    @objc func agentUsage(_ agents: [String], with reply: @escaping (Data) -> Void) {
        let kinds = Set(agents.compactMap(AgentUsageSource.init(rawValue:)))
        guard !kinds.isEmpty, let home = AgentsHelperPaths.home else {
            reply(Data())
            return
        }
        Self.agentsDataQueue.async {
            let since = Date().addingTimeInterval(-Self.usageHorizon)
            var batches: [(agent: String, entries: [AgentUsageEntry])] = []
            var unreadable = 0
            var live = Set<String>()
            for kind in kinds.sorted(by: { $0.rawValue < $1.rawValue }) {
                for file in kind.logFiles(home: home, modifiedSince: since) {
                    live.insert(file.path)
                    guard let entries = Self.usageEntries(of: file, kind: kind) else {
                        unreadable += 1
                        continue
                    }
                    batches.append((kind.rawValue, entries))
                }
            }
            // Forget files that were deleted or fell out of the horizon.
            Self.agentsLogCache.usage = Self.agentsLogCache.usage.filter { live.contains($0.key) }
            let report = AgentUsageReport(
                records: AgentUsageAggregator.aggregate(batches, since: since, calendar: .current),
                generatedAt: Date(), unreadableFiles: unreadable
            )
            reply((try? JSONEncoder().encode(report)) ?? Data())
        }
    }

    private static func usageEntries(of url: URL, kind: AgentUsageSource) -> [AgentUsageEntry]? {
        if kind == .opencode {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let cached = agentsLogCache.usage[url.path], cached.modified == modified { return cached.entries }
            var state = AgentsLogCache.UsageFile()
            state.modified = modified
            state.entries = AgentOpenCodeStore.usageEntry(messageFile: url).map { [$0] } ?? []
            agentsLogCache.usage[url.path] = state
            return state.entries
        }
        var state = agentsLogCache.usage[url.path] ?? AgentsLogCache.UsageFile()
        let ok = state.cursor.readNewLines(at: url, reset: {
            state.entries = []
            state.codex = AgentUsageParser.CodexReader()
        }) { line in
            switch kind {
            case .claude:
                guard AgentUsageParser.mayHoldClaudeUsage(line),
                      let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                      let entry = AgentUsageParser.claudeEntry(object) else { return }
                state.entries.append(entry)
            case .codex:
                guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
                state.codex.read(object)
            case .opencode:
                break
            }
        }
        guard ok else { return nil }
        agentsLogCache.usage[url.path] = state
        return kind == .codex ? state.codex.entries : state.entries
    }

    // MARK: - Session summary

    @objc func agentTranscriptSummary(_ agent: String, path: String, with reply: @escaping (Data) -> Void) {
        guard let kind = AgentHookAgent(rawValue: agent), let home = AgentsHelperPaths.home,
              let url = AgentTranscriptLocation.validatedTranscript(path: path, agent: kind, home: home)
        else {
            reply(Data())
            return
        }
        Self.agentsDataQueue.async {
            var state = Self.agentsLogCache.transcripts[url.path]
                ?? AgentsLogCache.TranscriptFile(reader: AgentTranscriptReader(agent: kind))
            let ok = state.cursor.readNewLines(at: url, reset: { state.reader = AgentTranscriptReader(agent: kind) }) {
                state.reader.read(line: $0)
            }
            guard ok else {
                reply(Data())
                return
            }
            Self.agentsLogCache.transcripts[url.path] = state
            if Self.agentsLogCache.transcripts.count > 64 {
                Self.agentsLogCache.transcripts.removeValue(forKey: Self.agentsLogCache.transcripts.keys.first { $0 != url.path } ?? "")
            }
            reply((try? JSONEncoder().encode(state.reader.summary)) ?? Data())
        }
    }

    // MARK: - Limits

    @objc func agentLimits(_ provider: String, with reply: @escaping (Data) -> Void) {
        guard let kind = AgentLimitProvider(rawValue: provider), let home = AgentsHelperPaths.home else {
            reply(Data())
            return
        }
        let encode: (AgentLimitReport) -> Void = { reply((try? JSONEncoder().encode($0)) ?? Data()) }
        switch kind {
        case .codex:
            Self.agentsDataQueue.async { encode(AgentCodexLimits.read(home: home)) }
        case .copilot:
            AgentCopilotLimits.fetch(home: home, completion: encode)
        case .claude:
            // Claude's limits arrive through the status line forwarder, not from the helper.
            encode(.unavailable(kind, "Claude's limits come from Claude Code's status line."))
        case .cursor, .antigravity, .grok, .opencode:
            encode(.unavailable(kind, kind.unsupportedReason ?? "Not available."))
        }
    }

    // MARK: - Other agents

    @objc func discoverAgentSessions(_ provider: String, with reply: @escaping (Data) -> Void) {
        guard provider == AgentUsageSource.opencode.rawValue, let home = AgentsHelperPaths.home else {
            reply(Data())
            return
        }
        Self.agentsDataQueue.async {
            reply((try? JSONEncoder().encode(AgentOpenCodeStore.recentSessions(home: home, limit: 20))) ?? Data())
        }
    }
}

/// GitHub Copilot's account endpoint, read with the sign-in GitHub's editor plugins store in
/// `~/.config/github-copilot`. The token is sent only to api.github.com and never kept.
enum AgentCopilotLimits {
    static let endpoint = URL(string: "https://api.github.com/copilot_internal/user")!

    static func token(home: String) -> String? {
        let folder = (home as NSString).appendingPathComponent(".config/github-copilot")
        for name in ["apps.json", "hosts.json"] {
            guard let data = FileManager.default.contents(atPath: (folder as NSString).appendingPathComponent(name)),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            for (key, value) in object where key.hasPrefix("github.com") {
                if let token = (value as? [String: Any])?["oauth_token"] as? String, !token.isEmpty { return token }
            }
        }
        return nil
    }

    static func fetch(home: String, completion: @escaping (AgentLimitReport) -> Void) {
        guard let token = token(home: home) else {
            completion(.unavailable(.copilot, "No GitHub Copilot sign-in was found in ~/.config/github-copilot. Sign in to Copilot in VS Code or a JetBrains IDE first."))
            return
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        URLSession(configuration: configuration).dataTask(with: request) { data, response, _ in
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data,
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let windows = AgentLimitParser.copilotWindows(object)
            else {
                let status = (response as? HTTPURLResponse)?.statusCode
                completion(.unavailable(.copilot, status == 401 || status == 403
                    ? "GitHub did not accept the stored Copilot sign-in."
                    : "GitHub did not return Copilot limits."))
                return
            }
            guard !windows.isEmpty else {
                completion(.unavailable(.copilot, "Your Copilot plan reports no limited quotas."))
                return
            }
            completion(AgentLimitReport(provider: AgentLimitProvider.copilot.rawValue, windows: windows, observedAt: Date(), source: .undocumentedEndpoint, unavailableReason: nil))
        }.resume()
    }
}

