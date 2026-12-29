//
//  AgentsXPCProtocol.swift
//  Notchyard
//
//  Helper methods for the Agents feature. Each does one job, checks its arguments and is
//  only called by the app while the user has switched the matching option on.
//

import Foundation

/// Result codes of `agentHooksStatus`.
enum AgentHookStatusCode: Int, Sendable {
    case notInstalled = 0
    case installed = 1
    /// The agent's configuration folder does not exist (the agent is not installed).
    case agentMissing = 2
    /// The configuration file exists but is not a JSON object; Notchyard leaves it alone.
    case unreadable = 3
}

@objc protocol BoringNotchXPCAgentsProtocol {
    /// Writes the forwarding script and adds Notchyard's entries to the agent's user hook
    /// file (`~/.claude/settings.json` or `~/.codex/hooks.json`), keeping every other entry.
    /// Replies whether it succeeded and, if not, a message for the user.
    func installAgentHooks(_ agent: String, port: Int, token: String, with reply: @escaping (Bool, String?) -> Void)
    /// Removes Notchyard's entries from the agent's hook file, and the script once no agent uses it.
    func removeAgentHooks(_ agent: String, with reply: @escaping (Bool, String?) -> Void)
    /// One `AgentHookStatusCode`.
    func agentHooksStatus(_ agent: String, with reply: @escaping (Int) -> Void)
    /// Types `text` followed by Return into the Terminal or iTerm tab whose device is `tty`
    /// (Apple Events; macOS asks for Automation consent the first time).
    func deliverAgentReply(_ text: String, toTTY tty: String, inApp bundleIdentifier: String, with reply: @escaping (Bool, String?) -> Void)
    /// Token counts from the agents' local logs, as JSON-encoded `AgentUsageReport`
    /// (numbers, model names and days only; no prompt or reply text leaves the helper).
    /// `sources` are `AgentUsageSource` raw values. Reads for about `budgetMilliseconds`
    /// and replies with what it has; while the report is not `complete`, call again to
    /// continue. What was read is kept in the app's Caches folder.
    func agentUsage(_ sources: [String], budgetMilliseconds: Int, with reply: @escaping (Data) -> Void)
    /// Forgets the usage read so far and deletes it from the Caches folder.
    func forgetAgentUsage(with reply: @escaping (Bool) -> Void)
    /// Model, token and timing summary of one session transcript, as JSON-encoded
    /// `AgentTranscriptSummary`. `path` must be a `.jsonl` file inside the agent's own log folder.
    func agentTranscriptSummary(_ agent: String, path: String, with reply: @escaping (Data) -> Void)
    /// Usage limits of one provider (`AgentLimitProvider` raw value), as JSON-encoded `AgentLimitReport`.
    func agentLimits(_ provider: String, with reply: @escaping (Data) -> Void)
    /// Routes Claude Code's status line through Notchyard's forwarder (which then runs the
    /// user's own status line command unchanged), or puts the original setting back.
    func setClaudeStatusLineForwarding(_ enabled: Bool, port: Int, token: String, with reply: @escaping (Bool, String?) -> Void)
    /// Whether the status line forwarder is installed.
    func claudeStatusLineForwarding(with reply: @escaping (Bool) -> Void)
    /// Recent sessions of an agent without hooks whose local state is readable (OpenCode),
    /// as JSON-encoded `[AgentDiscoveredSession]`.
    func discoverAgentSessions(_ provider: String, with reply: @escaping (Data) -> Void)
}
