//
//  AgentHookEvent.swift
//  Notchyard
//
//  One hook event as Claude Code or Codex sends it (JSON on the hook's stdin, forwarded
//  unchanged by the hook script), reduced to the fields the notch uses.
//

import Foundation

/// Where the agent runs, as the hook script saw it.
struct AgentHost: Sendable, Equatable, Codable {
    /// Terminal device name such as `ttys003`; empty when the agent has no terminal.
    var tty: String?
    /// Bundle identifier of the app that started the agent (Terminal, iTerm, an editor).
    var bundleIdentifier: String?
    /// `TERM_PROGRAM` of the agent's environment.
    var termProgram: String?

    var isEmpty: Bool { tty == nil && bundleIdentifier == nil && termProgram == nil }
}

struct AgentHookEvent: Sendable, Equatable {
    let agent: AgentHookAgent
    let name: String
    let sessionID: String
    var cwd: String?
    var transcriptPath: String?
    var model: String?
    var permissionMode: String?
    var turnID: String?
    var toolName: String?
    var toolUseID: String?
    var toolInput: AgentJSON?
    var permissionSuggestions: [AgentJSON] = []
    var prompt: String?
    var message: String?
    var notificationType: String?
    var lastAssistantMessage: String?
    var agentID: String?
    var agentType: String?
    var contextWindowSize: Int?
    var host = AgentHost()

    static let maximumBodySize = 4 * 1024 * 1024

    /// Event names are letters only; anything else in the URL is refused.
    static func isValidEventName(_ name: String) -> Bool {
        (1...40).contains(name.count) && name.allSatisfy { $0.isASCII && $0.isLetter }
    }

    /// Parses a forwarded payload. `eventName` comes from the URL; a payload naming a
    /// different event, or without a session, is refused.
    static func parse(agent: AgentHookAgent, eventName: String, body: Data, host: AgentHost) -> AgentHookEvent? {
        guard isValidEventName(eventName), body.count <= maximumBodySize,
              let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        else { return nil }
        if let named = object["hook_event_name"] as? String, named != eventName { return nil }
        guard let sessionID = object["session_id"] as? String,
              (1...200).contains(sessionID.count),
              !sessionID.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }

        func text(_ key: String) -> String? {
            guard let value = object[key] as? String, !value.isEmpty else { return nil }
            return value
        }

        var event = AgentHookEvent(agent: agent, name: eventName, sessionID: sessionID)
        event.cwd = text("cwd")
        event.transcriptPath = text("transcript_path")
        event.model = text("model")
        event.permissionMode = text("permission_mode")
        event.turnID = text("turn_id")
        event.toolName = text("tool_name")
        event.toolUseID = text("tool_use_id")
        if let input = object["tool_input"] { event.toolInput = AgentJSON(input) }
        event.permissionSuggestions = (object["permission_suggestions"] as? [Any])?.map(AgentJSON.init) ?? []
        event.prompt = text("prompt")
        event.message = text("message")
        event.notificationType = text("notification_type")
        event.lastAssistantMessage = text("last_assistant_message")
        event.agentID = text("agent_id")
        event.agentType = text("agent_type")
        if let window = object["context_window"] as? [String: Any] {
            event.contextWindowSize = (window["context_window_size"] as? NSNumber)?.intValue
        }
        event.host = host
        return event
    }
}
