//
//  AgentsDataHelper.swift
//  BoringNotchXPCHelper
//
//  Reads the agents' local logs for usage, session summaries and limits, and returns
//  numbers only. Called only while the user has switched the matching option on.
//

import Foundation

/// Reading state kept between calls, so only appended lines are read again.
private final class AgentsLogCache: @unchecked Sendable {
    struct TranscriptFile {
        var cursor = AgentLineCursor()
        var reader: AgentTranscriptReader
    }

    /// Created on first use; kept on disk in the app's Caches folder.
    var usage: AgentUsageScanner?
    var transcripts: [String: TranscriptFile] = [:]
}

extension BoringNotchXPCHelper {
    private static let agentsDataQueue = DispatchQueue(label: "BoringNotchXPCHelper.agents.data", qos: .utility)
    private static let agentsLogCache = AgentsLogCache()
    private static let usageBudgetRange = 100...10_000

    private static var usageCacheURL: URL {
        HelperAppData.library("Caches")
            .appendingPathComponent(HelperAppData.appBundleIdentifier, isDirectory: true)
            .appendingPathComponent("AgentUsage.plist")
    }

    // MARK: - Usage

    @objc func agentUsage(_ agents: [String], budgetMilliseconds: Int, with reply: @escaping (Data) -> Void) {
        let kinds = Set(agents.compactMap(AgentUsageSource.init(rawValue:)))
        guard !kinds.isEmpty, let home = AgentsHelperPaths.home else {
            reply(Data())
            return
        }
        let budget = Double(min(max(budgetMilliseconds, Self.usageBudgetRange.lowerBound), Self.usageBudgetRange.upperBound)) / 1000
        Self.agentsDataQueue.async {
            let scanner = Self.agentsLogCache.usage ?? AgentUsageScanner(home: home, cacheURL: Self.usageCacheURL)
            Self.agentsLogCache.usage = scanner
            let report = scanner.report(sources: kinds, budget: budget)
            reply((try? JSONEncoder().encode(report)) ?? Data())
        }
    }

    @objc func forgetAgentUsage(with reply: @escaping (Bool) -> Void) {
        Self.agentsDataQueue.async {
            if let scanner = Self.agentsLogCache.usage {
                scanner.forget()
            } else {
                try? FileManager.default.removeItem(at: Self.usageCacheURL)
            }
            Self.agentsLogCache.usage = nil
            reply(true)
        }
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
            encode(.unavailable(kind, .noSource, "Claude's limits come from Claude Code's status line."))
        case .cursor, .antigravity, .grok, .opencode:
            encode(.unavailable(kind, .noSource, kind.unsupportedReason ?? ""))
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

extension AgentCopilotLimits {
    static func fetch(home: String, completion: @escaping (AgentLimitReport) -> Void) {
        guard let token = token(home: home) else {
            completion(noSignIn)
            return
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        URLSession(configuration: configuration).dataTask(with: request) { data, response, _ in
            completion(report(status: (response as? HTTPURLResponse)?.statusCode, body: data))
        }.resume()
    }
}

