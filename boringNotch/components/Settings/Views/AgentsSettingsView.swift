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
    @ObservedObject private var data = AgentsDataStore.shared
    @ObservedObject private var codexApp = CodexAppSource.shared
    @Default(.agentsEnabled) private var enabled
    @Default(.agentUsageEnabled) private var usageEnabled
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
                    Toggle("Follow Codex app tasks from its local databases", isOn: Binding(
                        get: { codexApp.isEnabled },
                        set: { codexApp.setEnabled($0) }
                    ))
                    .settingsSearchAnchor(SearchKey.codexApp)
                    if codexApp.isEnabled {
                        Toggle("Notify when a Codex task finishes", isOn: Binding(
                            get: { codexApp.taskNotificationsEnabled },
                            set: { codexApp.setTaskNotificationsEnabled($0) }
                        ))
                        .settingsSearchAnchor(SearchKey.codexAppNotifications)
                        HStack {
                            Button(codexApp.hasSavedFolder ? "Change Codex data folder…" : "Choose ~/.codex folder…") {
                                codexApp.chooseCodexFolder()
                            }
                            if codexApp.hasSavedFolder {
                                Button("Forget folder access", role: .destructive) { codexApp.forgetCodexFolder() }
                            }
                        }
                        Text(codexApp.statusDescription)
                            .font(.caption)
                            .foregroundStyle(codexApp.errorMessage == nil ? Color.secondary : .orange)
                    }
                } header: {
                    Text("Codex app")
                } footer: {
                    Text("For the Codex desktop app, which may not run hooks. Notchyard checks the local Codex databases in the folder you choose every two seconds, through read-only SQLite connections: task titles and turn status only, never prompts or replies. A task the Codex hooks also report is shown once, with the hook details.")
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

                Section {
                    Toggle("Read token usage from the agents' local logs", isOn: Binding(
                        get: { usageEnabled },
                        set: { data.setUsageEnabled($0) }
                    ))
                    .settingsSearchAnchor(SearchKey.usage)
                } header: {
                    Text("Usage")
                } footer: {
                    Text("Notchyard's helper reads Claude Code's logs in ~/.claude/projects, Codex's in ~/.codex/sessions and OpenCode's local storage, and passes on only token counts per day and model; the text of prompts and replies stays in the helper and is not kept. So later reads only need what was added, the counts per response are kept in Notchyard's Caches folder until you switch this off. Costs are estimates at public API list prices.")
                }

                Section {
                    ForEach(AgentLimitProvider.allCases) { provider in
                        AgentLimitProviderRow(provider: provider)
                    }
                    if let message = data.statusLineMessage {
                        Text(message).font(.caption).foregroundStyle(.orange)
                    }
                    Defaults.Toggle(key: .agentLimitRing) {
                        Text("Show the most-used limit as a ring on the closed notch")
                    }
                    .settingsSearchAnchor(SearchKey.limitRing)
                } header: {
                    Text("Limits")
                } footer: {
                    Text("Each provider is off until you switch it on. Notchyard never estimates a limit: when a provider's numbers cannot be read it shows Not available.")
                }

                Section {
                    Defaults.Toggle(key: .agentShowOpenCode) {
                        Text("Show recent OpenCode sessions")
                    }
                    .settingsSearchAnchor(SearchKey.openCode)
                } header: {
                    Text("Other agents")
                } footer: {
                    Text("Reads session titles and folders from OpenCode's local storage (~/.local/share/opencode) and lists them in the Advanced panel. Notchyard does not read Cursor, GitHub Copilot, Antigravity or Grok sessions.")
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

private struct AgentLimitProviderRow: View {
    let provider: AgentLimitProvider
    @ObservedObject private var data = AgentsDataStore.shared

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.displayName)
                Text(provider.enabledKey == nil ? "Not available: \(provider.explanation)" : provider.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if provider.enabledKey != nil {
                if provider == .claude, data.statusLineBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Toggle("", isOn: Binding(
                        get: { provider.isSwitchedOn },
                        set: { value in Task { await data.setLimitEnabled(provider, value) } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .settingsSearchAnchor(AgentsSettingsView.SearchKey.limitKey(for: provider))
                }
            }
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
        case codexApp
        case codexAppNotifications
        case usage
        case limitsClaude
        case limitsCodex
        case limitsCopilot
        case limitRing
        case openCode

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
            case .codexApp:
                .init("Follow Codex app tasks from its local databases", section: "Codex app", keywords: ["Codex", "SQLite"], revealedBy: .enableAgents)
            case .codexAppNotifications:
                .init("Notify when a Codex task finishes", section: "Codex app", revealedBy: .codexApp)
            case .usage:
                .init("Read token usage from the agents' local logs", section: "Usage", keywords: ["tokens", "cost"], revealedBy: .enableAgents)
            case .limitsClaude:
                .init("Claude", section: "Limits", keywords: ["rate limit", "quota"], revealedBy: .enableAgents)
            case .limitsCodex:
                .init("Codex", section: "Limits", keywords: ["rate limit", "quota"], revealedBy: .enableAgents)
            case .limitsCopilot:
                .init("GitHub Copilot", section: "Limits", keywords: ["rate limit", "quota", "premium requests"], revealedBy: .enableAgents)
            case .limitRing:
                .init("Show the most-used limit as a ring on the closed notch", section: "Limits", revealedBy: .enableAgents)
            case .openCode:
                .init("Show recent OpenCode sessions", section: "Other agents", revealedBy: .enableAgents)
            }
        }

        /// The anchor of a provider's switch (providers without a source have none).
        static func limitKey(for provider: AgentLimitProvider) -> Self {
            switch provider {
            case .claude: .limitsClaude
            case .codex: .limitsCodex
            default: .limitsCopilot
            }
        }
    }
}
