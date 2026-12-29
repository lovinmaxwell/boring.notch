//
//  AgentsWorkspaceView.swift
//  Notchyard
//
//  The Agents workspace: up to two sessions side by side, each with its status, current
//  step, last reply, copy buttons and a reply field; a waiting request takes the place of
//  the reply in its session's card.
//

import Defaults
import SwiftUI

struct AgentsWorkspaceView: View {
    @ObservedObject private var manager = AgentsManager.shared
    @State private var page = 0
    @State private var showsAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            toolbar
            if showsAdvanced {
                AgentsAdvancedView()
            } else if manager.sessions.isEmpty {
                emptyState
            } else {
                sessionsRow
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text(showsAdvanced ? "Agents · Advanced" : "Agents")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            if manager.activeCount > 0 {
                Text("\(manager.activeCount) active")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if manager.sessions.count > 2, !showsAdvanced {
                pager
            }
            Button {
                manager.togglePrivacy()
            } label: {
                Image(systemName: manager.isPrivate ? "eye.slash.fill" : "eye")
                    .foregroundStyle(manager.isPrivate ? Color.orange : .white.opacity(0.7))
            }
            .buttonStyle(.plain)
            .help(manager.screenShared ? "Prompts and commands are hidden while the screen is shared" : "Hide prompts and commands")
            Button {
                withAnimation(.smooth) { showsAdvanced.toggle() }
            } label: {
                Image(systemName: showsAdvanced ? "rectangle.split.2x1" : "list.bullet.rectangle")
                    .foregroundStyle(.white.opacity(0.7))
            }
            .buttonStyle(.plain)
            .help(showsAdvanced ? "Sessions" : "Advanced: every session, usage and limits")
        }
        .font(.system(size: 12))
    }

    private var pageCount: Int { (manager.sessions.count + 1) / 2 }

    private var pager: some View {
        HStack(spacing: 4) {
            Button { page = max(0, page - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(page == 0)
            Text("\(min(page, pageCount - 1) + 1)/\(pageCount)")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
            Button { page = min(pageCount - 1, page + 1) } label: { Image(systemName: "chevron.right") }
                .disabled(page >= pageCount - 1)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.7))
    }

    private var sessionsRow: some View {
        let current = min(page, max(0, pageCount - 1))
        let visible = Array(manager.sessions.dropFirst(current * 2).prefix(2))
        return HStack(alignment: .top, spacing: 8) {
            ForEach(visible) { session in
                AgentSessionCard(session: session, request: manager.pendingRequests(for: session).first)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.5))
            Text(emptyMessage)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyMessage: String {
        if case .failed(let message) = manager.listener { return message }
        let connected = AgentHookAgent.allCases.filter { Defaults[$0.connectionKey] }
        if connected.isEmpty { return "Connect Claude Code or Codex in Settings > Agents." }
        return "No sessions yet. Start \(connected.map(\.displayName).joined(separator: " or ")) and it shows up here."
    }
}

/// One session: who, where, what it is doing, and its last reply or waiting request.
struct AgentSessionCard: View {
    let session: AgentSession
    let request: AgentPendingRequest?
    @ObservedObject private var manager = AgentsManager.shared
    @State private var replyText = ""
    @FocusState private var replyFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if let request {
                AgentRequestView(request: request, isPrivate: manager.isPrivate)
            } else {
                Text(manager.isPrivate ? session.currentTool ?? session.status.label : session.currentStep)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                replyBody
                Spacer(minLength: 0)
                actions
                replyField
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
        .overlay {
            if request != nil || session.status == .waiting {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.6), lineWidth: 1)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            AgentBadge(agent: session.agent, status: session.status, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.project)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text([session.agent.displayName, session.model].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            AgentStatusPill(status: request == nil ? session.status : .waiting)
        }
    }

    @ViewBuilder
    private var replyBody: some View {
        if manager.isPrivate {
            AgentHiddenText()
        } else if let reply = session.lastReply {
            Text(reply)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(7)
                .textSelection(.enabled)
        } else if let prompt = session.lastPrompt {
            Text(prompt)
                .font(.system(size: 11).italic())
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(2)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if session.lastReply != nil {
                Button { manager.copyLastMessage(of: session) } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .help("Copy the last message")
                if session.lastReply.flatMap(AgentText.copyableCode(in:)) != nil {
                    Button { manager.copyCode(of: session) } label: {
                        Label("Code", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .help("Copy only the code blocks of the last message")
                }
            }
            if session.host.bundleIdentifier != nil || session.host.termProgram != nil {
                Button { manager.openSession(session) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                    .help("Bring the session's window forward")
            }
            Spacer(minLength: 0)
            if let notice = manager.notices[session.id] {
                Text(notice)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.system(size: 10))
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.75))
    }

    private var replyField: some View {
        HStack(spacing: 6) {
            TextField("Reply", text: $replyText)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .focused($replyFocused)
                .onSubmit(send)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.08)))
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(replyText.isEmpty ? .white.opacity(0.3) : Color.effectiveAccent)
            }
            .buttonStyle(.plain)
            .disabled(replyText.isEmpty)
            .help("Send to the session")
        }
    }

    private func send() {
        let text = replyText
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        replyText = ""
        Task { await manager.sendReply(text, to: session) }
    }
}

/// A permission request, a question or a plan, with its answers.
struct AgentRequestView: View {
    let request: AgentPendingRequest
    let isPrivate: Bool
    @ObservedObject private var manager = AgentsManager.shared
    @State private var answers: [String: Set<String>] = [:]
    @State private var questionIndex = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch request.kind {
            case .permission:
                permission
            case .questions(let questions):
                questionView(questions)
            case .plan(let plan):
                planView(plan)
            }
            HStack(spacing: 6) {
                Button("Answer in the agent") { manager.decide(request.id, .noDecision) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .help("Let the agent ask in its own window")
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("\(max(0, Int(request.deadline.timeIntervalSince(context.date))))s")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Wants to use \(AgentToolSummary.displayName(request.toolName))")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
            if isPrivate {
                AgentHiddenText()
            } else {
                ScrollView {
                    Text(request.detail.isEmpty ? request.summary : request.detail)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 62)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.35)))
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                AgentActionButton(title: "Deny", tint: .red.opacity(0.8)) { manager.decide(request.id, .deny) }
                if request.canAlwaysAllow {
                    AgentActionButton(title: "Always", tint: .white.opacity(0.18)) { manager.decide(request.id, .alwaysAllow) }
                        .help("Allow, and let the agent remember it as it would from its own prompt")
                }
                AgentActionButton(title: "Allow", tint: .green.opacity(0.75)) { manager.decide(request.id, .allow) }
            }
        }
    }

    @ViewBuilder
    private func questionView(_ questions: [AgentQuestion]) -> some View {
        let index = min(questionIndex, questions.count - 1)
        let question = questions[index]
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(question.header ?? "Question")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.orange)
                if questions.count > 1 {
                    Text("\(index + 1) of \(questions.count)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            Text(isPrivate ? "Hidden" : question.question)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(3)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(question.options) { option in
                        let selected = answers[question.question, default: []].contains(option.label)
                        Button {
                            pick(option.label, in: question, questions: questions)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: question.allowsMultiple
                                      ? (selected ? "checkmark.square.fill" : "square")
                                      : (selected ? "largecircle.fill.circle" : "circle"))
                                Text(option.label).lineLimit(1)
                                if let detail = option.detail, !isPrivate {
                                    Text(detail).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 11))
                            .padding(.vertical, 3)
                            .padding(.horizontal, 6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(selected ? 0.16 : 0.06)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                    }
                }
            }
            .frame(maxHeight: 90)
            if question.allowsMultiple {
                HStack {
                    Spacer()
                    AgentActionButton(title: index == questions.count - 1 ? "Send" : "Next", tint: Color.effectiveAccent.opacity(0.8)) {
                        advance(questions: questions)
                    }
                    .disabled(answers[question.question, default: []].isEmpty)
                }
            }
        }
    }

    private func pick(_ label: String, in question: AgentQuestion, questions: [AgentQuestion]) {
        if question.allowsMultiple {
            answers[question.question, default: []].formSymmetricDifference([label])
        } else {
            answers[question.question] = [label]
            advance(questions: questions)
        }
    }

    private func advance(questions: [AgentQuestion]) {
        if questionIndex < questions.count - 1 {
            questionIndex += 1
            return
        }
        let result = Dictionary(uniqueKeysWithValues: questions.compactMap { question -> (String, String)? in
            guard let picked = answers[question.question], !picked.isEmpty else { return nil }
            // Keep the agent's option order.
            let ordered = question.options.map(\.label).filter(picked.contains)
            return (question.question, ordered.joined(separator: ", "))
        })
        manager.decide(request.id, .answers(result))
    }

    private func planView(_ plan: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Plan ready for review")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
            if isPrivate {
                AgentHiddenText()
            } else {
                ScrollView {
                    Text(plan)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 70)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                AgentActionButton(title: "Keep planning", tint: .white.opacity(0.18)) { manager.decide(request.id, .deny) }
                AgentActionButton(title: "Approve", tint: .green.opacity(0.75)) { manager.decide(request.id, .allow) }
            }
        }
    }
}

struct AgentActionButton: View {
    let title: LocalizedStringKey
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }
}

struct AgentHiddenText: View {
    var body: some View {
        Label("Hidden", systemImage: "eye.slash")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
    }
}

struct AgentStatusPill: View {
    let status: AgentSessionStatus

    var body: some View {
        Text(status.label)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(status.tint.opacity(0.25)))
            .foregroundStyle(status.tint)
    }
}

/// The agent's symbol on a rounded square, with a status dot.
struct AgentBadge: View {
    let agent: AgentHookAgent
    let status: AgentSessionStatus
    let size: CGFloat

    var body: some View {
        Image(systemName: agent.symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(agent.tint.opacity(0.85)))
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(status.tint)
                    .frame(width: size * 0.32, height: size * 0.32)
                    .overlay(Circle().stroke(.black, lineWidth: 1.5))
                    .offset(x: size * 0.08, y: size * 0.08)
            }
    }
}

extension AgentSessionStatus {
    var tint: Color {
        switch self {
        case .working: .green
        case .waiting: .orange
        case .idle: .mint
        case .ended: .gray
        }
    }
}

extension AgentHookAgent {
    var tint: Color {
        switch self {
        case .claude: Color(red: 0.80, green: 0.45, blue: 0.32)
        case .codex: Color(red: 0.25, green: 0.42, blue: 0.85)
        }
    }
}
