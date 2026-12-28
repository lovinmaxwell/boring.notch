//
//  EyeBreakLiveActivity.swift
//  boringNotch
//
//  Closed and expanded presentations of a 20-20-20 eye break: the closed
//  notch shows the countdown on its wings, opening the notch offers skip
//  and snooze.
//

import Defaults
import SwiftUI

private func eyeBreakCountdownText(_ seconds: Int) -> String {
    let clamped = max(0, seconds)
    return String(format: "%d:%02d", clamped / 60, clamped % 60)
}

/// Closed notch: an eye glyph on one wing, the countdown on the other.
struct EyeBreakLiveActivity: View {
    @EnvironmentObject var vm: BoringViewModel
    let banner: EyeBreakBannerState

    private var itemSize: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "eye")
                .font(.system(size: max(7, itemSize * 0.5), weight: .medium))
                .foregroundStyle(Color.effectiveAccent)
                .frame(width: itemSize, height: itemSize)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - cornerRadiusInsets.closed.top)

            Text(eyeBreakCountdownText(banner.remainingSeconds))
                .font(.system(size: max(9, itemSize * 0.46), weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .contentTransition(.numericText(countsDown: true))
                .animation(.smooth, value: banner.remainingSeconds)
                .frame(width: max(44, itemSize * 2.4), alignment: .center)
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Eye break, \(eyeBreakCountdownText(banner.remainingSeconds))"))
    }
}

/// Open notch: the countdown with its progress, and skip / snooze.
struct EyeBreakExpandedView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var manager = EyeBreakReminderManager.shared
    let banner: EyeBreakBannerState

    private var progressValue: Double {
        guard banner.breakDurationSeconds > 0 else { return 0 }
        let completed = banner.breakDurationSeconds - max(0, banner.remainingSeconds)
        return Double(completed) / Double(banner.breakDurationSeconds)
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "eye")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.effectiveAccent)
                .frame(width: 42, height: 42)
                .background(Circle().fill(Color.effectiveAccent.opacity(0.15)))

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Eye break")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 8)
                    Text(eyeBreakCountdownText(banner.remainingSeconds))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.95))
                        .contentTransition(.numericText(countsDown: true))
                }

                Text("Look at something about 20 feet away.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)

                ProgressView(value: progressValue)
                    .tint(Color.effectiveAccent)
                    .controlSize(.small)
                    .animation(.smooth, value: banner.remainingSeconds)
            }

            VStack(spacing: 6) {
                Button {
                    manager.snoozeBreak()
                    vm.close()
                } label: {
                    Text("Snooze \(banner.snoozeMinutes)m")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(minWidth: 96)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.effectiveAccent)
                        )
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    manager.skipBreak()
                    vm.close()
                } label: {
                    Text("Skip")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
