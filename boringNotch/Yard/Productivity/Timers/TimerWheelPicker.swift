//
//  TimerWheelPicker.swift
//  Notchyard
//
//  A vertical number wheel for the timer pickers: scroll or drag to turn it, click the
//  numbers above or below to step once. Each step taps the trackpad (when haptics are on).
//

import AppKit
import Defaults
import SwiftUI

struct TimerWheelPicker: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unit: String

    @State private var scrollSteps = WheelStepAccumulator(threshold: 12)
    @State private var dragSteps = WheelStepAccumulator(threshold: 16)
    @State private var lastDrag: CGFloat = 0

    private let rowHeight: CGFloat = 22

    var body: some View {
        VStack(spacing: 0) {
            number(WheelStepAccumulator.step(value, by: -1, in: range), emphasis: false)
                .onTapGesture { step(-1) }
            number(value, emphasis: true)
            number(WheelStepAccumulator.step(value, by: 1, in: range), emphasis: false)
                .onTapGesture { step(1) }
        }
        .frame(width: 44)
        .overlay(alignment: .center) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(height: rowHeight + 4)
                .allowsHitTesting(false)
        }
        .mask(
            LinearGradient(
                stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3),
                        .init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        )
        .overlay(alignment: .trailing) {
            Text(unit)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .offset(x: 10)
                .allowsHitTesting(false)
        }
        .background(ScrollWheelCatcher { delta in
            // Fingers (or the wheel) moving up turn the wheel to larger numbers, like dragging.
            let steps = scrollSteps.add(delta)
            if steps != 0 { step(steps) }
        })
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { drag in
                    let delta = drag.translation.height - lastDrag
                    lastDrag = drag.translation.height
                    // Dragging up brings the larger numbers below into the middle.
                    let steps = dragSteps.add(-delta)
                    if steps != 0 { step(steps) }
                }
                .onEnded { _ in
                    lastDrag = 0
                    dragSteps.reset()
                }
        )
        .accessibilityElement()
        .accessibilityLabel(Text(unit))
        .accessibilityValue(Text("\(value)"))
        .accessibilityAdjustableAction { direction in
            step(direction == .increment ? 1 : -1)
        }
    }

    private func number(_ number: Int, emphasis: Bool) -> some View {
        Text(String(format: "%02d", number))
            .font(.system(size: emphasis ? 20 : 13, weight: emphasis ? .semibold : .regular, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(emphasis ? 1 : 0.4))
            .frame(height: rowHeight)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .contentTransition(.numericText())
    }

    private func step(_ steps: Int) {
        let next = WheelStepAccumulator.step(value, by: steps, in: range)
        guard next != value else { return }
        withAnimation(.snappy(duration: 0.15)) { value = next }
        if Defaults[.enableHaptics] {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
}

/// Reports vertical scroll-wheel deltas (in points) over its area.
struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class CatcherView: NSView {
        var onScroll: ((CGFloat) -> Void)?

        override func scrollWheel(with event: NSEvent) {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12
            // Natural scrolling flips the sign; undo it so the wheel follows the fingers.
            onScroll?(event.isDirectionInvertedFromDevice ? -delta : delta)
        }
    }
}
