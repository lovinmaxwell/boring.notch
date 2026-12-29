//
//  AgentStatusLinePayload.swift
//  Notchyard
//
//  The part of Claude Code's status line input the notch uses: the plan's rate limits and
//  the session's context use and cost (all documented status line fields).
//

import Foundation

struct AgentStatusLinePayload: Sendable, Equatable {
    let sessionID: String
    /// nil when Claude Code sent no `rate_limits` (API keys, or before the first reply).
    let windows: [AgentLimitWindow]?
    let contextUsedPercent: Double?
    let contextWindowSize: Int?
    let costUSD: Double?
    let model: String?

    static func parse(_ data: Data, now: Date) -> AgentStatusLinePayload? {
        guard data.count <= AgentHookEvent.maximumBodySize,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sessionID = object["session_id"] as? String, (1...200).contains(sessionID.count)
        else { return nil }
        let context = object["context_window"] as? [String: Any]
        let model = object["model"] as? [String: Any]
        return AgentStatusLinePayload(
            sessionID: sessionID,
            windows: AgentLimitParser.claudeStatusLineWindows(object, now: now),
            contextUsedPercent: (context?["used_percentage"] as? NSNumber)?.doubleValue,
            contextWindowSize: (context?["context_window_size"] as? NSNumber)?.intValue,
            costUSD: ((object["cost"] as? [String: Any])?["total_cost_usd"] as? NSNumber)?.doubleValue,
            model: model?["id"] as? String ?? model?["display_name"] as? String
        )
    }
}
