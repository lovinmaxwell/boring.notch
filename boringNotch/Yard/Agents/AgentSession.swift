//
//  AgentSession.swift
//  Notchyard
//
//  What the notch knows about one agent session, and how each hook event changes it.
//

import Foundation

enum AgentSessionStatus: String, Sendable, Codable {
    /// Working on a prompt.
    case working
    /// Needs the user: a permission prompt or a question in the agent's own window.
    case waiting
    /// Finished its turn; waiting for the next prompt.
    case idle
    /// The session ended.
    case ended

    var label: String {
        switch self {
        case .working: "Working"
        case .waiting: "Needs you"
        case .idle: "Done"
        case .ended: "Ended"
        }
    }
}

struct AgentTodo: Sendable, Equatable, Codable, Identifiable {
    enum State: String, Sendable, Codable { case pending, inProgress, completed }
    var id: Int
    var title: String
    var state: State
}

struct AgentSubagent: Sendable, Equatable, Codable, Identifiable {
    var id: String
    var kind: String
    var summary: String
    var isRunning: Bool
}

/// One tool call, with the full command or change behind it.
struct AgentAction: Sendable, Equatable, Identifiable {
    var id: String
    var tool: String
    var summary: String
    var detail: String
    var date: Date
    var isFinished = false
}

/// Where a session's data comes from.
enum AgentSessionSource: String, Sendable, Codable {
    /// The agent's hooks (live events).
    case hooks
    /// The Codex app's local databases (read-only; titles and turn status only).
    case codexApp
}

struct AgentSession: Sendable, Equatable, Identifiable {
    static let maximumActions = 30

    let agent: AgentHookAgent
    let sessionID: String
    var id: String { Self.key(agent: agent, sessionID: sessionID) }

    var source: AgentSessionSource = .hooks
    /// The conversation's title, when the source knows it.
    var title: String?
    var cwd: String?
    var model: String?
    var permissionMode: String?
    var transcriptPath: String?
    var contextWindowSize: Int?
    /// From Claude Code's status line, when its forwarder is on.
    var contextUsedPercent: Double?
    var costUSD: Double?
    var host = AgentHost()

    var status: AgentSessionStatus = .idle
    var currentTool: String?
    var currentDetail: String?
    var lastPrompt: String?
    var lastReply: String?
    var lastNotice: String?

    var startedAt: Date
    var updatedAt: Date
    var turnStartedAt: Date?
    var endedAt: Date?
    var toolCount = 0

    var todos: [AgentTodo] = []
    var subagents: [AgentSubagent] = []
    var actions: [AgentAction] = []

    static func key(agent: AgentHookAgent, sessionID: String) -> String { "\(agent.rawValue):\(sessionID)" }

    var project: String {
        guard let cwd, !cwd.isEmpty else { return title ?? agent.displayName }
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? cwd : name
    }

    /// One line describing what the agent is doing.
    var currentStep: String {
        switch status {
        case .working:
            if let currentTool { return currentDetail.map { "\(currentTool) · \($0)" } ?? currentTool }
            return "Thinking"
        case .waiting:
            return lastNotice ?? currentTool.map { "Waiting to use \($0)" } ?? "Waiting for you"
        case .idle:
            return source == .codexApp ? (lastNotice ?? "Finished") : "Finished"
        case .ended:
            return "Session ended"
        }
    }

    /// Applies one event (for this session) and returns the result.
    func applying(_ event: AgentHookEvent, at date: Date) -> AgentSession {
        var session = self
        // A hook event makes this a hook session, whatever reported it first.
        session.source = .hooks
        session.updatedAt = date
        if let cwd = event.cwd { session.cwd = cwd }
        if let model = event.model { session.model = model }
        if let mode = event.permissionMode { session.permissionMode = mode }
        if let path = event.transcriptPath { session.transcriptPath = path }
        if let size = event.contextWindowSize, size > 0 { session.contextWindowSize = size }
        if event.host.tty != nil || event.host.bundleIdentifier != nil {
            session.host = event.host
        }

        switch event.name {
        case "SessionStart":
            if session.status == .ended { session.endedAt = nil }
            session.status = .idle
        case "UserPromptSubmit":
            session.status = .working
            session.lastPrompt = event.prompt ?? session.lastPrompt
            session.turnStartedAt = date
            session.currentTool = nil
            session.currentDetail = nil
            session.lastNotice = nil
            session.endedAt = nil
        case "PreToolUse":
            session.status = .working
            session.lastNotice = nil
            if let tool = event.toolName {
                let input = event.toolInput ?? .null
                session.currentTool = AgentToolSummary.displayName(tool)
                session.currentDetail = AgentToolSummary.summary(tool: tool, input: input)
                session.toolCount += 1
                session.recordAction(event: event, tool: tool, input: input, date: date)
                session.noteSpecialTool(tool, input: input, event: event)
            }
        case "PostToolUse":
            if session.status != .waiting { session.status = .working }
            if let id = event.toolUseID, let index = session.actions.lastIndex(where: { $0.id == id }) {
                session.actions[index].isFinished = true
            }
        case "PermissionRequest":
            session.status = .waiting
            if let tool = event.toolName {
                session.currentTool = AgentToolSummary.displayName(tool)
                session.currentDetail = AgentToolSummary.summary(tool: tool, input: event.toolInput ?? .null)
            }
            session.lastNotice = nil
        case "Notification":
            switch event.notificationType {
            case "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input":
                session.status = .waiting
                session.lastNotice = event.message
            case "idle_prompt":
                session.status = .idle
            default:
                if let message = event.message { session.lastNotice = message }
            }
        case "Stop":
            session.status = .idle
            session.lastReply = event.lastAssistantMessage ?? session.lastReply
            session.currentTool = nil
            session.currentDetail = nil
            session.lastNotice = nil
            for index in session.subagents.indices { session.subagents[index].isRunning = false }
        case "SubagentStop":
            if let index = session.subagents.firstIndex(where: {
                $0.isRunning && (event.agentType == nil || $0.kind == event.agentType)
            }) {
                session.subagents[index].isRunning = false
            }
        case "SessionEnd":
            session.status = .ended
            session.endedAt = date
            session.currentTool = nil
            session.currentDetail = nil
        default:
            break
        }
        return session
    }

    private mutating func recordAction(event: AgentHookEvent, tool: String, input: AgentJSON, date: Date) {
        let id = event.toolUseID ?? "\(toolCount)-\(tool)"
        actions.append(AgentAction(
            id: id,
            tool: AgentToolSummary.displayName(tool),
            summary: AgentToolSummary.summary(tool: tool, input: input) ?? "",
            detail: AgentToolSummary.detail(tool: tool, input: input),
            date: date
        ))
        if actions.count > Self.maximumActions { actions.removeFirst(actions.count - Self.maximumActions) }
    }

    private mutating func noteSpecialTool(_ tool: String, input: AgentJSON, event: AgentHookEvent) {
        switch tool {
        case "TodoWrite":
            if let list = input["todos"]?.array {
                todos = list.enumerated().compactMap { index, item in
                    guard let title = item["content"]?.string ?? item["activeForm"]?.string else { return nil }
                    let state: AgentTodo.State
                    switch item["status"]?.string {
                    case "completed": state = .completed
                    case "in_progress": state = .inProgress
                    default: state = .pending
                    }
                    return AgentTodo(id: index, title: title, state: state)
                }
            }
        case "Task", "Agent":
            let kind = input["subagent_type"]?.string ?? "agent"
            let summary = input["description"]?.string ?? kind
            subagents.append(AgentSubagent(id: event.toolUseID ?? UUID().uuidString, kind: kind, summary: summary, isRunning: true))
            if subagents.count > 20 { subagents.removeFirst(subagents.count - 20) }
        default:
            break
        }
    }
}

/// Short and full descriptions of a tool call.
enum AgentToolSummary {
    static func displayName(_ tool: String) -> String {
        if tool.hasPrefix("mcp__") {
            let parts = tool.split(separator: "_", omittingEmptySubsequences: true)
            return parts.dropFirst().joined(separator: " ")
        }
        switch tool {
        case "apply_patch": return "Edit"
        case "Bash", "shell", "exec_command": return "Bash"
        default: return tool
        }
    }

    static func summary(tool: String, input: AgentJSON) -> String? {
        if let command = input["command"] {
            if let text = command.string { return firstLine(of: tool == "apply_patch" ? patchFiles(text) : text) }
            if let parts = command.array?.compactMap(\.string), !parts.isEmpty {
                return firstLine(of: parts.joined(separator: " "))
            }
        }
        for key in ["file_path", "notebook_path", "path"] {
            if let path = input[key]?.string { return (path as NSString).lastPathComponent }
        }
        for key in ["pattern", "url", "query", "description", "prompt"] {
            if let value = input[key]?.string { return firstLine(of: value) }
        }
        return nil
    }

    /// The full command or change, for the Advanced panel.
    static func detail(tool: String, input: AgentJSON) -> String {
        if let command = input["command"] {
            if let text = command.string { return clipped(text) }
            if let parts = command.array?.compactMap(\.string) { return clipped(parts.joined(separator: " ")) }
        }
        if let old = input["old_string"]?.string, let new = input["new_string"]?.string {
            let header = input["file_path"]?.string.map { "\($0)\n" } ?? ""
            let removed = old.split(separator: "\n", omittingEmptySubsequences: false).map { "- \($0)" }
            let added = new.split(separator: "\n", omittingEmptySubsequences: false).map { "+ \($0)" }
            return clipped(header + (removed + added).joined(separator: "\n"))
        }
        if let edits = input["edits"]?.array {
            let header = input["file_path"]?.string.map { "\($0)\n" } ?? ""
            let body = edits.compactMap { edit -> String? in
                guard let old = edit["old_string"]?.string, let new = edit["new_string"]?.string else { return nil }
                return (old.split(separator: "\n", omittingEmptySubsequences: false).map { "- \($0)" }
                    + new.split(separator: "\n", omittingEmptySubsequences: false).map { "+ \($0)" }).joined(separator: "\n")
            }.joined(separator: "\n…\n")
            return clipped(header + body)
        }
        if let content = input["content"]?.string {
            let header = input["file_path"]?.string.map { "\($0)\n" } ?? ""
            return clipped(header + content)
        }
        if let data = try? JSONSerialization.data(withJSONObject: input.foundationValue, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
           let text = String(data: data, encoding: .utf8) {
            return clipped(text)
        }
        return ""
    }

    private static func patchFiles(_ patch: String) -> String {
        let files = patch.split(separator: "\n").compactMap { line -> String? in
            for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] where line.hasPrefix(prefix) {
                return (String(line.dropFirst(prefix.count)) as NSString).lastPathComponent
            }
            return nil
        }
        return files.isEmpty ? "patch" : files.joined(separator: ", ")
    }

    private static func firstLine(of text: String) -> String {
        let line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.count > 160 ? String(line.prefix(160)) + "…" : line
    }

    private static func clipped(_ text: String) -> String {
        text.count > 20_000 ? String(text.prefix(20_000)) + "\n…" : text
    }
}
