//
//  AgentsDataClient.swift
//  Notchyard
//
//  App-side wrappers for the helper methods behind usage, session summaries, limits and
//  the Claude status line forwarder.
//

import AsyncXPCConnection
import Foundation

extension XPCHelperClient {
    /// One slice of reading: about `budgetMilliseconds` of work, then what is known so far.
    func agentUsage(_ sources: [AgentUsageSource], budgetMilliseconds: Int) async -> AgentUsageReport? {
        let data: Data? = await agentCall { service, done in
            service.agentUsage(sources.map(\.rawValue), budgetMilliseconds: budgetMilliseconds) { done($0) }
        }
        return data.flatMap { try? JSONDecoder().decode(AgentUsageReport.self, from: $0) }
    }

    func forgetAgentUsage() async {
        _ = await agentCall { service, done in
            service.forgetAgentUsage { done($0) }
        }
    }

    func agentTranscriptSummary(_ agent: AgentHookAgent, path: String) async -> AgentTranscriptSummary? {
        let data: Data? = await agentCall { service, done in
            service.agentTranscriptSummary(agent.rawValue, path: path) { done($0) }
        }
        return data.flatMap { try? JSONDecoder().decode(AgentTranscriptSummary.self, from: $0) }
    }

    func agentLimits(_ provider: AgentLimitProvider) async -> AgentLimitReport? {
        let data: Data? = await agentCall { service, done in
            service.agentLimits(provider.rawValue) { done($0) }
        }
        return data.flatMap { try? JSONDecoder().decode(AgentLimitReport.self, from: $0) }
    }

    func setClaudeStatusLineForwarding(_ enabled: Bool, port: Int, token: String) async -> AgentHelperOutcome {
        await agentCall { service, done in
            service.setClaudeStatusLineForwarding(enabled, port: port, token: token) { ok, message in
                done(ok ? .done : .failed(message ?? "Could not change Claude Code's status line."))
            }
        } ?? .helperUnavailable
    }

    func claudeStatusLineForwarding() async -> Bool? {
        await agentCall { service, done in
            service.claudeStatusLineForwarding { done($0) }
        }
    }

    func discoverAgentSessions(_ source: AgentUsageSource) async -> [AgentDiscoveredSession] {
        let data: Data? = await agentCall { service, done in
            service.discoverAgentSessions(source.rawValue) { done($0) }
        }
        return data.flatMap { try? JSONDecoder().decode([AgentDiscoveredSession].self, from: $0) } ?? []
    }
}
