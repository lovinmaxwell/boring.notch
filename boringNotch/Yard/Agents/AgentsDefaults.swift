//
//  AgentsDefaults.swift
//  Notchyard
//
//  Settings of the Agents workspace. Everything that reads another app's data is off
//  until the user switches it on.
//

import Defaults
import Foundation

extension Defaults.Keys {
    /// Master switch: the Agents workspace, its live activity and the loopback listener.
    static let agentsEnabled = Key<Bool>("agentsEnabled", default: false)
    /// The user connected this agent's hooks (the helper keeps the files in step).
    static let agentHooksClaude = Key<Bool>("agentHooksClaude", default: false)
    static let agentHooksCodex = Key<Bool>("agentHooksCodex", default: false)
    /// Loopback port the hook script posts to; picked once, on the first connection.
    static let agentHookPort = Key<Int>("agentHookPort", default: 0)
    /// Hold permission requests and questions until they are answered in the notch.
    static let agentApprovalsInNotch = Key<Bool>("agentApprovalsInNotch", default: true)
    /// Seconds to wait for an answer in the notch before the agent asks in its own window.
    static let agentApprovalWaitSeconds = Key<Int>("agentApprovalWaitSeconds", default: 60)
    /// Open the notch on the Agents workspace when an agent asks for something.
    static let agentOpenNotchOnRequest = Key<Bool>("agentOpenNotchOnRequest", default: false)
    /// Type replies into the session's Terminal or iTerm tab (Automation); otherwise copy
    /// the reply and bring the session's app forward.
    static let agentRepliesTypeIntoTerminal = Key<Bool>("agentRepliesTypeIntoTerminal", default: false)
    /// Hide prompts, commands and replies.
    static let agentPrivacyMode = Key<Bool>("agentPrivacyMode", default: false)
    /// Hide them automatically while macOS reports the screen is being shared.
    static let agentPrivacyWhenSharing = Key<Bool>("agentPrivacyWhenSharing", default: true)
    /// Show running agents on the closed notch.
    static let agentLiveActivity = Key<Bool>("agentLiveActivity", default: true)
    /// Read token counts from the agents' local logs (through the helper).
    static let agentUsageEnabled = Key<Bool>("agentUsageEnabled", default: false)
    /// Limits per provider; each reads something different, explained before it is switched on.
    static let agentLimitsClaude = Key<Bool>("agentLimitsClaude", default: false)
    static let agentLimitsCodex = Key<Bool>("agentLimitsCodex", default: false)
    static let agentLimitsCopilot = Key<Bool>("agentLimitsCopilot", default: false)
    /// Show the most-used limit as a ring on the closed notch.
    static let agentLimitRing = Key<Bool>("agentLimitRing", default: true)
    /// List recent OpenCode sessions from its local storage.
    static let agentShowOpenCode = Key<Bool>("agentShowOpenCode", default: false)
}

extension AgentHookAgent {
    var connectionKey: Defaults.Key<Bool> {
        switch self {
        case .claude: .agentHooksClaude
        case .codex: .agentHooksCodex
        }
    }

    /// SF Symbol used for this agent's badge.
    var symbol: String {
        switch self {
        case .claude: "sparkle"
        case .codex: "chevron.left.forwardslash.chevron.right"
        }
    }
}
