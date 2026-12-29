//
//  AgentsAdvancedView.swift
//  Notchyard
//
//  The Advanced panel: every session (open and completed) with its numbers, and for the
//  selected one its plan, subagents and the full command or change behind each step; plus
//  usage from the local logs and the providers' limits.
//

import Defaults
import SwiftUI

struct AgentsAdvancedView: View {
    enum Section: String, CaseIterable, Identifiable {
        case sessions = "Sessions"
        case completed = "Completed"
        case usage = "Usage"
        case limits = "Limits"
        var id: String { rawValue }
    }

    @ObservedObject private var manager = AgentsManager.shared
    @ObservedObject private var data = AgentsDataStore.shared
    @State private var section: Section = .sessions
    @State private var selectedID: String?

    private var list: [AgentSession] {
        section == .sessions ? manager.sessions : manager.completed
    }

    private var selected: AgentSession? {
        list.first { $0.id == selectedID } ?? list.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("", selection: $section) {
                    ForEach(Section.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340)
                Spacer()
                if section == .completed, !manager.completed.isEmpty {
                    Button("Archive all") { manager.archiveCompleted() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.7))
                        .help("Remove the completed sessions from this list")
                }
            }
            if section == .usage {
                AgentsUsageView()
            } else if section == .limits {
                AgentsLimitsView()
            } else if list.isEmpty && (section == .completed || data.discovered.isEmpty) {
                Text(section == .sessions ? "No open sessions." : "No completed sessions.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(list) { session in
                                AgentSessionRow(session: session, isSelected: session.id == selected?.id)
                                    .onTapGesture { selectedID = session.id }
                            }
                            if section == .sessions, !data.discovered.isEmpty {
                                AgentDiscoveredList(sessions: data.discovered, isPrivate: manager.isPrivate)
                            }
                        }
                    }
                    .frame(width: 230)
                    if let selected {
                        AgentSessionDetail(session: selected, summary: data.summaries[selected.id], isPrivate: manager.isPrivate)
                    }
                }
            }
        }
        .onAppear { data.setAdvancedVisible(true) }
        .onDisappear { data.setAdvancedVisible(false) }
    }
}

/// Recent sessions of agents without hooks (read-only).
struct AgentDiscoveredList: View {
    let sessions: [AgentDiscoveredSession]
    let isPrivate: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("OpenCode").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                .padding(.top, 4)
            ForEach(sessions) { session in
                VStack(alignment: .leading, spacing: 1) {
                    Text(isPrivate ? "Hidden" : session.title).font(.system(size: 11)).lineLimit(1)
                    HStack(spacing: 4) {
                        if let directory = session.directory {
                            Text((directory as NSString).lastPathComponent)
                        }
                        Text(session.updatedAt, style: .relative)
                    }
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.03)))
            }
        }
    }
}

struct AgentSessionRow: View {
    let session: AgentSession
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            AgentBadge(agent: session.agent, status: session.status, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.project)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(AgentSessionMetrics.line(for: session, now: Date()))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(isSelected ? 0.14 : 0.05)))
        .contentShape(Rectangle())
    }
}

struct AgentSessionDetail: View {
    let session: AgentSession
    var summary: AgentTranscriptSummary?
    let isPrivate: Bool
    @State private var expandedAction: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                metrics
                if !session.todos.isEmpty {
                    block("Plan") {
                        ForEach(session.todos) { todo in
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Image(systemName: todo.state == .completed ? "checkmark.circle.fill"
                                      : todo.state == .inProgress ? "circle.dotted" : "circle")
                                    .foregroundStyle(todo.state == .completed ? .green : todo.state == .inProgress ? .orange : .secondary)
                                Text(isPrivate ? "Hidden" : todo.title)
                                    .strikethrough(todo.state == .completed)
                                    .lineLimit(2)
                            }
                            .font(.system(size: 10))
                        }
                    }
                }
                if !session.subagents.isEmpty {
                    block("Subagents") {
                        ForEach(session.subagents) { agent in
                            HStack(spacing: 5) {
                                Circle().fill(agent.isRunning ? Color.green : .gray).frame(width: 6, height: 6)
                                Text(agent.kind).fontWeight(.medium)
                                Text(isPrivate ? "" : agent.summary).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .font(.system(size: 10))
                        }
                    }
                }
                if !session.actions.isEmpty {
                    block("Steps") {
                        ForEach(session.actions.reversed()) { action in
                            VStack(alignment: .leading, spacing: 3) {
                                Button {
                                    expandedAction = expandedAction == action.id ? nil : action.id
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: expandedAction == action.id ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 8))
                                        Text(action.tool).fontWeight(.medium)
                                        Text(isPrivate ? "" : action.summary).foregroundStyle(.secondary).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text(action.date, style: .time).foregroundStyle(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if expandedAction == action.id {
                                    if isPrivate {
                                        AgentHiddenText()
                                    } else {
                                        Text(action.detail)
                                            .font(.system(size: 9, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(6)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.35)))
                                    }
                                }
                            }
                            .font(.system(size: 10))
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var metrics: some View {
        let items = AgentSessionMetrics.items(for: session, summary: summary, now: Date())
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.label) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(LocalizedStringKey(item.label)).font(.system(size: 9)).foregroundStyle(.secondary)
                    Text(item.value).font(.system(size: 11, weight: .semibold).monospacedDigit()).lineLimit(1)
                }
            }
        }
    }

    private func block<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            content()
        }
    }
}

/// The numbers shown for a session.
enum AgentSessionMetrics {
    struct Item: Equatable {
        let label: String
        let value: String
    }

    static func duration(of session: AgentSession, now: Date) -> TimeInterval {
        max(0, (session.endedAt ?? now).timeIntervalSince(session.startedAt))
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m \(total % 60)s" }
        return "\(total / 3600)h \(total % 3600 / 60)m"
    }

    static func line(for session: AgentSession, now: Date) -> String {
        [session.model, formatDuration(duration(of: session, now: now)), "\(session.toolCount) steps"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func items(for session: AgentSession, summary: AgentTranscriptSummary?, now: Date) -> [Item] {
        var items = [
            Item(label: "Status", value: session.status.label),
            Item(label: "Model", value: session.model ?? summary?.model ?? "—"),
            Item(label: "Duration", value: formatDuration(duration(of: session, now: now))),
            Item(label: "Steps", value: "\(session.toolCount)"),
        ]
        if let summary, summary.responses > 0 {
            items.append(Item(label: "Tokens", value: AgentNumberFormat.tokens(summary.totalTokens)))
            items.append(Item(label: "Output", value: AgentNumberFormat.tokens(summary.output)))
            if let rate = summary.outputPerMinute {
                items.append(Item(label: "Speed", value: "\(AgentNumberFormat.tokens(Int(rate.rounded())))/min"))
            }
        }
        if let percent = contextPercent(session: session, summary: summary) {
            items.append(Item(label: "Context", value: "\(Int(percent.rounded()))%"))
        } else if let window = session.contextWindowSize ?? summary?.contextWindow {
            items.append(Item(label: "Context window", value: AgentNumberFormat.tokens(window)))
        }
        if let cost = session.costUSD {
            items.append(Item(label: "Cost", value: cost.formatted(.currency(code: "USD"))))
        } else if let summary, let model = session.model ?? summary.model, let rates = AgentPricing.rates(for: model) {
            let estimate = (Double(summary.input) * rates.input + Double(summary.output) * rates.output
                + Double(summary.cacheRead) * rates.cacheRead + Double(summary.cacheWrite) * rates.cacheWrite) / 1_000_000
            items.append(Item(label: "Est. cost", value: estimate.formatted(.currency(code: "USD"))))
        }
        if let mode = session.permissionMode {
            items.append(Item(label: "Mode", value: mode))
        }
        return items
    }
}

extension AgentSessionMetrics {
    /// Share of the context window in use: Claude Code's own figure when its status line is
    /// forwarded, else the latest response's context size over the known window.
    static func contextPercent(session: AgentSession, summary: AgentTranscriptSummary?) -> Double? {
        if let percent = session.contextUsedPercent { return percent }
        guard let tokens = summary?.contextTokens, let window = session.contextWindowSize ?? summary?.contextWindow, window > 0 else { return nil }
        return min(100, Double(tokens) / Double(window) * 100)
    }
}

enum AgentNumberFormat {
    /// 950, 12.3K, 4.5M.
    static func tokens(_ value: Int) -> String {
        let number = Double(value)
        if value >= 1_000_000 { return String(format: "%.1fM", number / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fK", number / 1_000) }
        return "\(value)"
    }
}
