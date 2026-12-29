//
//  PomodoroView.swift
//  boringNotch
//
//  Open-notch tab and closed-notch live activity for the focus timer.
//

import Defaults
import SwiftUI

struct PomodoroRing: View {
    let progress: Double
    let tint: Color
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // A zero-length arc still draws its round cap as a dot.
                .opacity(progress > 0 ? 1 : 0)
                .animation(.linear(duration: 0.25), value: progress)
        }
    }
}

struct PomodoroView: View {
    @ObservedObject var pomodoro = PomodoroManager.shared
    @ObservedObject var blocker = DistractionBlocker.shared
    @Default(.pomodoroSessionsBeforeLongBreak) var sessionsBeforeLongBreak
    @Default(.pomodoroShowStats) var showStats
    @Default(.pomodoroAmbientSounds) var ambientSounds

    /// The ambient-sound strip takes a row, so the ring shrinks to keep the
    /// tab inside the smallest open-notch height.
    private var ringSize: CGFloat { ambientSounds ? 88 : 112 }

    var body: some View {
        VStack(spacing: 6) {
            timerRow
            if ambientSounds {
                AmbientSoundBar(accent: pomodoro.phase.tint)
                    .frame(height: 24)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { pomodoro.refreshStats() }
    }

    private var timerRow: some View {
        HStack(spacing: 28) {
            ZStack {
                PomodoroRing(progress: pomodoro.progress, tint: pomodoro.phase.tint, lineWidth: 9)
                VStack(spacing: 2) {
                    Text(pomodoro.formattedRemaining)
                        .font(.system(size: ambientSounds ? 22 : 26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.smooth, value: pomodoro.formattedRemaining)
                    Text(pomodoro.isRunning ? "Running" : (pomodoro.isActive ? "Paused" : "Ready"))
                        .font(.caption2)
                        .foregroundStyle(.gray)
                }
            }
            .frame(width: ringSize, height: ringSize)

            VStack(alignment: .leading, spacing: ambientSounds ? 8 : 12) {
                Label(pomodoro.phase.title, systemImage: pomodoro.phase.icon)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(pomodoro.phase.tint)
                    .contentTransition(.opacity)

                if let focusTitle = pomodoro.focusTitle {
                    Text(focusTitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.top, -6)
                }

                sessionDots

                HStack(spacing: 10) {
                    controlButton(icon: "arrow.counterclockwise", help: "Reset") {
                        pomodoro.reset()
                    }
                    .disabled(!pomodoro.isActive && pomodoro.phase == .focus && pomodoro.completedFocusSessions == 0)

                    controlButton(icon: pomodoro.isRunning ? "pause.fill" : "play.fill", help: pomodoro.isRunning ? "Pause" : "Start", prominent: true) {
                        pomodoro.toggle()
                    }

                    controlButton(icon: "forward.end.fill", help: "Skip to next phase") {
                        pomodoro.skip()
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var sessionDots: some View {
        let total = max(1, sessionsBeforeLongBreak)
        return HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { index in
                Circle()
                    .fill(index < pomodoro.completedFocusSessions ? PomodoroPhase.focus.tint : Color.white.opacity(0.15))
                    .frame(width: 7, height: 7)
            }
            Text("\(min(pomodoro.completedFocusSessions, total))/\(total)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.gray)
            if blocker.isActive {
                Label(String(blocker.interruptionsBlocked), systemImage: "eye.slash")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.gray)
                    .help(Text("Distracting apps hidden this focus session", comment: "Tooltip for the hidden-apps counter in the timer tab."))
            }
            if showStats {
                todayStats
                    .padding(.leading, 8)
            }
        }
    }

    private var todayStats: some View {
        HStack(spacing: 4) {
            Image(systemName: "flame.fill")
                .font(.system(size: 9))
                .foregroundStyle(PomodoroPhase.focus.tint.opacity(0.8))
            Text(Self.focusTimeString(pomodoro.today.focusSeconds))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text("·")
                .foregroundStyle(.white.opacity(0.3))
            Text("\(pomodoro.today.sessions)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
        }
        .monospacedDigit()
        .help(Text("Focus time and sessions completed today", comment: "Tooltip for the Timer tab's statistics."))
    }

    private func buttonSize(_ prominent: Bool) -> CGFloat {
        switch (prominent, ambientSounds) {
        case (true, false): 44
        case (true, true): 38
        case (false, false): 34
        case (false, true): 30
        }
    }

    static func focusTimeString(_ seconds: Double) -> String {
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }

    private func controlButton(icon: String, help: LocalizedStringKey, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: prominent ? 18 : 14, weight: .semibold))
                .foregroundStyle(prominent ? .black : .white)
                .frame(width: buttonSize(prominent), height: buttonSize(prominent))
                .background(Circle().fill(prominent ? Color.white : Color.white.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Compact countdown shown on both sides of the closed notch.
struct PomodoroLiveActivity: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var pomodoro = PomodoroManager.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared

    static let sideWidth: CGFloat = 44
    static let announcementWidth: CGFloat = 96

    private var isAnnouncing: Bool {
        coordinator.expandingView.show && coordinator.expandingView.type == .pomodoro
    }

    var body: some View {
        let iconSize = max(0, vm.effectiveClosedNotchHeight - 12)
        HStack {
            ZStack {
                PomodoroRing(progress: pomodoro.progress, tint: pomodoro.phase.tint, lineWidth: 2.5)
                Image(systemName: pomodoro.phase.icon)
                    .font(.system(size: iconSize * 0.42, weight: .semibold))
                    .foregroundStyle(pomodoro.phase.tint)
            }
            .frame(width: iconSize, height: iconSize)
            .frame(width: Self.sideWidth, alignment: .leading)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - 4 + 2 * MusicLiveActivityMargin(Defaults[.musicLiveActivityMargin]).inner)

            Group {
                if isAnnouncing {
                    Text(pomodoro.phase.title)
                        .foregroundStyle(pomodoro.phase.tint)
                        .lineLimit(1)
                        .transition(.blurReplace)
                } else {
                    Text(pomodoro.formattedRemaining)
                        .monospacedDigit()
                        .foregroundStyle(pomodoro.isRunning ? .white : .gray)
                        .contentTransition(.numericText(countsDown: true))
                        .transition(.blurReplace)
                }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .frame(width: isAnnouncing ? Self.announcementWidth : Self.sideWidth, alignment: .trailing)
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
        .animation(.smooth, value: isAnnouncing)
        .animation(.smooth, value: pomodoro.formattedRemaining)
    }
}
