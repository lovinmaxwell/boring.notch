//
//  TimersView.swift
//  Notchyard
//
//  The Timers workspace (wheel pickers on the left, the running timers on the right), the
//  closed-notch countdown for one timer, and the card shown in the open notch when one ends.
//

import Defaults
import SwiftUI

struct TimersView: View {
    @ObservedObject private var center = TimerCenter.shared
    @Default(.timersRecentDurations) private var recent
    @State private var hours = 0
    @State private var minutes = 5
    @State private var seconds = 0

    private var pickedDuration: TimeInterval {
        CountdownSchedule.duration(hours: hours, minutes: minutes, seconds: seconds)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 8) {
                HStack(spacing: 14) {
                    TimerWheelPicker(value: $hours, range: 0...23, unit: "h")
                    TimerWheelPicker(value: $minutes, range: 0...59, unit: "m")
                    TimerWheelPicker(value: $seconds, range: 0...59, unit: "s")
                }
                .padding(.trailing, 8)
                HStack(spacing: 6) {
                    ForEach(recent.prefix(2), id: \.self) { duration in
                        Button {
                            center.start(duration: TimeInterval(duration))
                        } label: {
                            Text(CountdownSchedule.formatted(TimeInterval(duration)))
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .fixedSize()
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(.horizontal, 7)
                                .frame(height: 20)
                                .background(Capsule().fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .disabled(!center.canAddTimer)
                        .help(Text("Start a \(CountdownSchedule.defaultLabel(for: TimeInterval(duration))) timer"))
                    }
                    Button {
                        center.start(duration: pickedDuration)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .fixedSize()
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .frame(height: 22)
                            .background(Capsule().fill(Color.white))
                    }
                    .buttonStyle(.plain)
                    .disabled(pickedDuration < 1 || !center.canAddTimer)
                    .opacity(pickedDuration < 1 || !center.canAddTimer ? 0.4 : 1)
                }
            }
            .frame(width: 210)

            timerList
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var timerList: some View {
        let timers = center.ordered
        if timers.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "timer")
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.3))
                Text("Turn the wheels and press Start. Several timers can run at once.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(timers) { timer in
                        TimerRow(timer: timer, now: center.now)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct TimerRow: View {
    let timer: CountdownTimer
    let now: Date
    @ObservedObject private var center = TimerCenter.shared

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                PomodoroRing(progress: timer.progress(at: now), tint: tint, lineWidth: 3)
                Image(systemName: timer.isFinished ? "bell.fill" : "timer")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(timer.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                Text(timer.isFinished ? String(localized: "Done") : CountdownSchedule.formatted(timer.remaining(at: now)))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(timer.isRunning || timer.isFinished ? .white : .gray)
                    .contentTransition(.numericText(countsDown: true))
            }
            Spacer(minLength: 0)

            if timer.isFinished {
                rowButton("arrow.clockwise", help: "Repeat") { center.repeatTimer(timer.id) }
            } else {
                rowButton(timer.isRunning ? "pause.fill" : "play.fill", help: timer.isRunning ? "Pause" : "Resume") {
                    center.togglePause(timer.id)
                }
            }
            rowButton("xmark", help: "Stop") { center.stop(timer.id) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(timer.isFinished ? 0.12 : 0.06)))
        .animation(.smooth, value: timer.remaining(at: now).rounded(.up))
    }

    private var tint: Color { timer.isFinished ? .orange : .cyan }

    private func rowButton(_ icon: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Closed notch: a ring on one wing, the time left (or "Done") on the other.
struct CountdownLiveActivity: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var center = TimerCenter.shared
    let id: UUID

    static let sideWidth: CGFloat = 52

    var body: some View {
        let iconSize = max(0, vm.effectiveClosedNotchHeight - 12)
        let timer = center.timer(id)
        let finished = timer?.isFinished ?? false
        let tint: Color = finished ? .orange : .cyan
        HStack {
            ZStack {
                PomodoroRing(progress: timer?.progress(at: center.now) ?? 1, tint: tint, lineWidth: 2.5)
                Image(systemName: finished ? "bell.fill" : "timer")
                    .font(.system(size: iconSize * 0.42, weight: .semibold))
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, options: .repeating, isActive: finished)
            }
            .frame(width: iconSize, height: iconSize)
            .frame(width: Self.sideWidth, alignment: .leading)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - 4 + 2 * MusicLiveActivityMargin(Defaults[.musicLiveActivityMargin]).inner)

            Text(finished ? String(localized: "Done") : CountdownSchedule.formatted(timer?.remaining(at: center.now) ?? 0))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(finished ? .orange : (timer?.isRunning == true ? .white : .gray))
                .contentTransition(.numericText(countsDown: true))
                .lineLimit(1)
                .frame(width: Self.sideWidth, alignment: .trailing)
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(timer?.label ?? ""))
    }
}

/// Open notch, when a timer has ended: Stop or Repeat. It leaves on its own after a minute.
struct TimerEndCardView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var center = TimerCenter.shared
    let timer: CountdownTimer

    private var secondsLeft: Int {
        guard case .finished(let at) = timer.state else { return 0 }
        return max(0, Int((CountdownSchedule.endCardLifetime - center.now.timeIntervalSince(at)).rounded(.up)))
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "bell.fill")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.orange)
                .symbolEffect(.bounce, options: .repeating)
                .frame(width: 42, height: 42)
                .background(Circle().fill(Color.orange.opacity(0.15)))

            VStack(alignment: .leading, spacing: 3) {
                Text("Timer done")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(timer.label)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Text("Closes in \(secondsLeft) s")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer(minLength: 8)

            Button {
                center.repeatTimer(timer.id)
            } label: {
                Label("Repeat", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(minWidth: 86)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.14)))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                center.stop(timer.id)
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(minWidth: 86)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
