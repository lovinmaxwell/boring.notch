//
//  AgentsSettingsView.swift
//  Notchyard
//
//  Settings > Agents: follow Claude Code and Codex sessions in the notch, answer their
//  requests, reply, and the privacy options. Everything is off until switched on.
//

import Defaults
import SwiftUI

struct AgentsSettingsView: View {
    @ObservedObject private var manager = AgentsManager.shared
    @Default(.agentsEnabled) private var enabled
    @Default(.agentApprovalsInNotch) private var approvalsInNotch
    @Default(.agentApprovalWaitSeconds) private var approvalWait
    @Default(.agentRepliesTypeIntoTerminal) private var typeIntoTerminal

    var body: some View {
        Form {
            Section {
                Toggle("Follow coding agents in the notch", isOn: Binding(
                    get: { enabled },
                    set: { manager.setEnabled($0) }
                ))
                .settingsSearchAnchor(SearchKey.enableAgents)
                if case .failed(let message) = manager.listener {
                    HStack {
                        Text(message).font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button("Use another port") { manager.chooseNewPort() }
                    }
                }
            } header: {
                Text("Agents")
            } footer: {
                Text("Adds an Agents workspace and shows working agents on the closed notch. Agents report to Notchyard through hooks you connect below; Notchyard listens for them on this Mac only (127.0.0.1) and ignores any request without this installation's secret token.")
            }

            if enabled {
                Section {
                    ForEach(AgentHookAgent.allCases, id: \.self) { agent in
                        AgentConnectionRow(agent: agent, state: manager.connections[agent] ?? .unknown)
                    }
                } header: {
                    Text("Connections")
                } footer: {
                    Text("Connecting adds Notchyard entries to the agent's hook file (~/.claude/settings.json or ~/.codex/hooks.json) and keeps your own hooks. The entries send each event (session, prompt, tool, permission request, reply) to Notchyard; when Notchyard is not running they do nothing and the agent works as usual. Codex asks you to review new hooks once: run /hooks in Codex and trust the Notchyard entries.")
                }

                Section {
                    Toggle("Answer permission requests and questions in the notch", isOn: $approvalsInNotch)
                        .settingsSearchAnchor(SearchKey.approvals)
                    if approvalsInNotch {
                        Stepper(value: $approvalWait, in: AgentsManager.approvalWaitRange, step: 10) {
                            HStack {
                                Text("Wait for an answer")
                                Spacer()
                                Text("\(approvalWait) s").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        Defaults.Toggle(key: .agentOpenNotchOnRequest) {
                            Text("Open the notch when an agent asks")
                        }
                        .settingsSearchAnchor(SearchKey.openOnRequest)
                    }
                } header: {
                    Text("Requests")
                } footer: {
                    Text("While Notchyard waits for your answer the agent's own prompt is held back; after the wait, or when you choose Answer in the agent, the agent asks in its own window as usual.")
                }

                Section {
                    Toggle("Type replies into the session's Terminal or iTerm tab", isOn: $typeIntoTerminal)
                        .settingsSearchAnchor(SearchKey.typeReplies)
                } header: {
                    Text("Replies")
                } footer: {
                    Text(typeIntoTerminal
                         ? "Notchyard's helper types the reply into the tab the session runs in and presses Return. macOS asks once for permission to control Terminal or iTerm. For other apps the reply is copied and the app is brought forward."
                         : "A reply is copied to the clipboard and the session's app is brought forward, so you can paste it.")
                }

                Section {
                    Defaults.Toggle(key: .agentPrivacyMode) {
                        Text("Hide prompts, commands and replies")
                    }
                    .settingsSearchAnchor(SearchKey.privacy)
                    Defaults.Toggle(key: .agentPrivacyWhenSharing) {
                        Text("Hide them while the screen is shared")
                    }
                    .settingsSearchAnchor(SearchKey.privacyWhenSharing)
                    Defaults.Toggle(key: .agentLiveActivity) {
                        Text("Show agents on the closed notch")
                    }
                    .settingsSearchAnchor(SearchKey.liveActivity)
                } header: {
                    Text("Privacy and display")
                } footer: {
                    Text("Automatic hiding follows what macOS reports for Screen Sharing and Remote Management. Other apps that share or record the screen are not reported to Notchyard; use the eye button in the Agents workspace for those.")
                }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Agents")
        .task(id: enabled) {
            if enabled { await manager.refreshConnectionStates() }
        }
    }
}

private struct AgentConnectionRow: View {
    let agent: AgentHookAgent
    let state: AgentsManager.ConnectionState
    @ObservedObject private var manager = AgentsManager.shared

    var body: some View {
        HStack(spacing: 10) {
            AgentBadge(agent: agent, status: state == .connected ? .working : .ended, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.displayName)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(isProblem ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if state == .busy {
                ProgressView().controlSize(.small)
            } else if state == .connected {
                Button("Disconnect") { Task { await manager.setConnected(agent, false) } }
            } else {
                Button("Connect") { Task { await manager.setConnected(agent, true) } }
                    .disabled(state == .agentMissing || state == .unreadable)
            }
        }
    }

    private var isProblem: Bool {
        switch state {
        case .failed, .unreadable: true
        default: false
        }
    }

    private var statusText: String {
        let file = "~/\(agent.configRelativePath.folder)/\(agent.configRelativePath.file)"
        switch state {
        case .unknown, .busy: return "Checking…"
        case .connected: return "Connected through \(file)."
        case .notConnected: return "Not connected."
        case .agentMissing: return "Not found: ~/\(agent.configRelativePath.folder) does not exist."
        case .unreadable: return "\(file) is not valid JSON, so Notchyard leaves it alone."
        case .failed(let message): return message
        }
    }
}

extension AgentsSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case enableAgents
        case approvals
        case openOnRequest
        case typeReplies
        case privacy
        case privacyWhenSharing
        case liveActivity

        static let tab = SettingsTab.agents

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableAgents:
                .init("Follow coding agents in the notch", section: "Agents", keywords: ["Claude Code", "Codex", "hooks"])
            case .approvals:
                .init("Answer permission requests and questions in the notch", section: "Requests", revealedBy: .enableAgents)
            case .openOnRequest:
                .init("Open the notch when an agent asks", section: "Requests", revealedBy: .approvals)
            case .typeReplies:
                .init("Type replies into the session's Terminal or iTerm tab", section: "Replies", revealedBy: .enableAgents)
            case .privacy:
                .init("Hide prompts, commands and replies", section: "Privacy and display", keywords: ["privacy"], revealedBy: .enableAgents)
            case .privacyWhenSharing:
                .init("Hide them while the screen is shared", section: "Privacy and display", keywords: ["screen sharing"], revealedBy: .enableAgents)
            case .liveActivity:
                .init("Show agents on the closed notch", section: "Privacy and display", revealedBy: .enableAgents)
            }
        }
    }
}
