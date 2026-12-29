//
//  AgentRequest.swift
//  Notchyard
//
//  A permission request or question an agent is waiting on, the user's answer, and the
//  hook output that carries the answer back to the agent.
//

import Foundation

struct AgentQuestion: Sendable, Equatable, Identifiable {
    struct Option: Sendable, Equatable, Identifiable {
        var id: String { label }
        let label: String
        let detail: String?
    }

    var id: String { question }
    let question: String
    let header: String?
    let options: [Option]
    let allowsMultiple: Bool
}

enum AgentDecision: Sendable, Equatable {
    case allow
    /// Allow and keep the agent's own "don't ask again" rule.
    case alwaysAllow
    case deny
    /// Answers to a question, keyed by question text. Several picks are joined with ", ".
    case answers([String: String])
    /// Leave it to the agent's own prompt.
    case noDecision
}

struct AgentPendingRequest: Sendable, Equatable, Identifiable {
    enum Kind: Sendable, Equatable {
        case permission
        case questions([AgentQuestion])
        /// A plan the agent wants approved before it starts.
        case plan(String)
    }

    let id: UUID
    let sessionKey: String
    let agent: AgentHookAgent
    let toolName: String
    let toolInput: AgentJSON
    let suggestions: [AgentJSON]
    let receivedAt: Date
    let deadline: Date

    init(event: AgentHookEvent, id: UUID = UUID(), receivedAt: Date, wait: TimeInterval) {
        self.id = id
        sessionKey = AgentSession.key(agent: event.agent, sessionID: event.sessionID)
        agent = event.agent
        toolName = event.toolName ?? "Tool"
        toolInput = event.toolInput ?? .null
        suggestions = event.permissionSuggestions
        self.receivedAt = receivedAt
        deadline = receivedAt.addingTimeInterval(wait)
    }

    var kind: Kind {
        guard agent == .claude else { return .permission }
        switch toolName {
        case "AskUserQuestion":
            let questions = (toolInput["questions"]?.array ?? []).compactMap { item -> AgentQuestion? in
                guard let text = item["question"]?.string else { return nil }
                let options = (item["options"]?.array ?? []).compactMap { option -> AgentQuestion.Option? in
                    guard let label = option["label"]?.string else { return nil }
                    return .init(label: label, detail: option["description"]?.string)
                }
                return AgentQuestion(
                    question: text, header: item["header"]?.string, options: options,
                    allowsMultiple: item["multiSelect"]?.bool ?? false
                )
            }
            return questions.isEmpty ? .permission : .questions(questions)
        case "ExitPlanMode":
            return .plan(toolInput["plan"]?.string ?? "")
        default:
            return .permission
        }
    }

    /// Claude Code's own "don't ask again" rules for this request, when it offered any.
    var alwaysAllowRules: [AgentJSON] {
        guard agent == .claude else { return [] }
        return suggestions.filter { $0["type"]?.string == "addRules" && $0["behavior"]?.string == "allow" }
    }

    var canAlwaysAllow: Bool { kind == .permission && !alwaysAllowRules.isEmpty }

    var summary: String { AgentToolSummary.summary(tool: toolName, input: toolInput) ?? AgentToolSummary.displayName(toolName) }
    var detail: String { AgentToolSummary.detail(tool: toolName, input: toolInput) }
}

/// The JSON a permission hook prints for each answer. Both agents read the same shape;
/// Codex accepts only `behavior` and `message`.
enum AgentHookResponse {
    static let denyMessage = "The user denied this from Notchyard."

    static func body(for decision: AgentDecision, request: AgentPendingRequest) -> Data {
        var verdict: [String: Any]
        switch decision {
        case .noDecision:
            return Data()
        case .allow:
            verdict = ["behavior": "allow"]
            if case .plan = request.kind, request.agent == .claude {
                verdict["updatedInput"] = request.toolInput.foundationValue
            }
        case .alwaysAllow:
            verdict = ["behavior": "allow"]
            let rules = request.alwaysAllowRules
            if !rules.isEmpty { verdict["updatedPermissions"] = rules.map(\.foundationValue) }
        case .deny:
            verdict = ["behavior": "deny", "message": denyMessage]
        case .answers(let answers):
            guard request.agent == .claude, case .object(var input) = request.toolInput else { return Data() }
            input["answers"] = .object(answers.mapValues(AgentJSON.string))
            verdict = ["behavior": "allow", "updatedInput": AgentJSON.object(input).foundationValue]
        }
        let output: [String: Any] = [
            "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": verdict] as [String: Any],
        ]
        return (try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])) ?? Data()
    }
}
