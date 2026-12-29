//
//  AgentsLiveActivity.swift
//  Notchyard
//
//  Agents on the closed notch: the agent's badge (with the number of active sessions) on
//  one side; on the other a raised hand while an agent waits for the user, a spinner while
//  they work, or a check when one just finished. Clicking opens the Agents workspace.
//

import SwiftUI

struct AgentsLiveActivity: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var manager = AgentsManager.shared
    @ObservedObject private var data = AgentsDataStore.shared

    private var itemSize: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }

    /// The session the closed notch is about: one waiting for the user, else the most recent.
    private var leadSession: AgentSession? {
        if let request = manager.requests.first, let session = manager.session(for: request) { return session }
        if let key = manager.finishedSessionKey, manager.activeCount == 0,
           let session = manager.sessions.first(where: { $0.id == key }) { return session }
        return manager.sessions.first
    }

    var body: some View {
        Button {
            (NSApp.delegate as? AppDelegate)?.showAgentsWorkspace()
        } label: {
            NotchActivityHost(
                contentID: "agents",
                safeAreaWidth: vm.closedNotchSize.width,
                height: vm.effectiveClosedNotchHeight,
                maximumWidth: windowSize.width - 2 * cornerRadiusInsets.closed.bottom
            ) {
                AgentsClosedBadge(
                    agent: leadSession?.agent ?? .claude,
                    status: leadSession?.status ?? .working,
                    count: manager.activeCount,
                    size: itemSize
                )
            } trailing: {
                AgentsClosedIndicator(state: indicatorState, size: itemSize, limitUsed: data.ringWindow?.usedPercent)
            }
        }
        .buttonStyle(.plain)
        .help("Open Agents")
    }

    private var indicatorState: AgentsClosedIndicator.State {
        if manager.needsAttention { return .waiting(manager.requests.count) }
        if manager.activeCount > 0 { return .working }
        return .finished
    }
}

struct AgentsClosedBadge: View {
    let agent: AgentHookAgent
    let status: AgentSessionStatus
    let count: Int
    let size: CGFloat

    var body: some View {
        AgentBadge(agent: agent, status: status, size: size)
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: max(7, size * 0.36), weight: .bold).monospacedDigit())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 3)
                        .background(Capsule().fill(.white))
                        .offset(x: size * 0.2, y: -size * 0.15)
                }
            }
            .accessibilityLabel("\(count) agent sessions")
    }
}

struct AgentsClosedIndicator: View {
    enum State: Equatable {
        case waiting(Int)
        case working
        case finished
    }

    let state: State
    let size: CGFloat
    /// Share of the most-used limit, drawn as a ring around the indicator.
    var limitUsed: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.State private var raised = false
    @SwiftUI.State private var spinning = false

    var body: some View {
        Group {
            switch state {
            case .waiting:
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: size * 0.62, weight: .semibold))
                    .foregroundStyle(.orange)
                    .rotationEffect(.degrees(raised ? -12 : 8), anchor: .bottom)
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { raised = true }
                    }
                    .accessibilityLabel("An agent is waiting for you")
            case .working:
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(Color.green, style: StrokeStyle(lineWidth: max(1.5, size * 0.11), lineCap: .round))
                    .frame(width: size * 0.62, height: size * 0.62)
                    .rotationEffect(.degrees(spinning ? 360 : 0))
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spinning = true }
                    }
                    .accessibilityLabel("Agents are working")
            case .finished:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size * 0.62))
                    .foregroundStyle(.mint)
                    .accessibilityLabel("An agent finished")
            }
        }
        .frame(width: size, height: size)
        .background {
            if let limitUsed {
                ZStack {
                    Circle().stroke(.white.opacity(0.15), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: min(1, max(0, limitUsed / 100)))
                        .stroke(limitUsed >= 90 ? Color.red : limitUsed >= 70 ? .orange : .white.opacity(0.8),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: size + 6, height: size + 6)
                .accessibilityLabel("\(Int(limitUsed.rounded()))% of the most-used limit")
            }
        }
    }
}
