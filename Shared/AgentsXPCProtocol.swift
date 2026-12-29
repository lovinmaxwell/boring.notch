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
}
