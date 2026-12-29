// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  PanGesture.swift
//  boringNotch
//
//  Created by Richard Kunkli on 21/08/2024.
//

import AppKit
import SwiftUI
import Combine
import Defaults

enum PanDirection {
    case left, right, up, down

    var isHorizontal: Bool { self == .left || self == .right }
    var sign: CGFloat { (self == .right || self == .down) ? 1 : -1 }

    func signed(from translation: CGSize) -> CGFloat { (isHorizontal ? translation.width : translation.height) * sign }
    func signed(deltaX: CGFloat, deltaY: CGFloat) -> CGFloat { (isHorizontal ? deltaX : deltaY) * sign }
}

/// Content scroll views own their wheel events before the notch considers them gestures.
enum PanGestureScrollRouting {
    @MainActor static func targetsScrollView(_ event: NSEvent) -> Bool {
        guard let contentView = event.window?.contentView else { return false }
        let point = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        var target = contentView.hitTest(point)
        while let view = target {
            // Frozen calendar labels use a clip view and forward their wheel to the timeline.
            if view is NSScrollView || view is NSClipView { return true }
            target = view.superview
        }
        return false
    }
}

extension View {
    func panGesture(direction: PanDirection, enabled: Bool = true, threshold: CGFloat = 4, action: @escaping (CGFloat, NSEvent.Phase) -> Void) -> some View {
        self
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard enabled else { return }
                        let s = direction.signed(from: value.translation)
                        guard s > 0, s.magnitude >= threshold else { return }
                        action(s.magnitude, .changed)
                    }
                    .onEnded { _ in
                        guard enabled else { return }
                        action(0, .ended)
                    },
                including: enabled ? .all : .subviews
            )
            .background(ScrollMonitor(direction: direction, enabled: enabled, threshold: threshold, action: action))
    }
}

extension View {
    /// Two-finger horizontal trackpad swipe over this view, reported once per gesture as the direction
    /// the fingers moved. Scroll events only, so clicks on the view keep working.
    func horizontalSwipe(threshold: CGFloat = 25, action: @escaping (PanDirection) -> Void) -> some View {
        background(HorizontalSwipeMonitor(threshold: threshold, action: action))
    }
}

private struct HorizontalSwipeMonitor: NSViewRepresentable {
    let threshold: CGFloat
    let action: (PanDirection) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        context.coordinator.install(on: view)
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.action = action
    }

    /// Lets clicks reach the SwiftUI content; scrolls are read by the event monitor instead
    private final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.remove() }

    func makeCoordinator() -> Coordinator { Coordinator(threshold: threshold, action: action) }

    @MainActor final class Coordinator: NSObject {
        let threshold: CGFloat
        var action: (PanDirection) -> Void
        private var monitor: Any?
        private var accumulated: CGFloat = 0
        private var firedThisGesture = false
        private var lastEvent: Date = .distantPast

        init(threshold: CGFloat, action: @escaping (PanDirection) -> Void) {
            self.threshold = threshold
            self.action = action
        }

        func install(on view: NSView) {
            remove()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self, weak view] event in
                guard let self, let view, event.window === view.window,
                      view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
                self.handle(event)
                return event
            }
        }

        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handle(_ event: NSEvent) {
            // Momentum after the fingers lift belongs to the gesture that already fired
            guard event.momentumPhase.isEmpty else { return }
            // A new gesture: trackpads mark it with a phase, mice by a pause between wheel ticks
            if event.phase == .began || event.phase == .mayBegin || Date().timeIntervalSince(lastEvent) > 0.3 {
                accumulated = 0
                firedThisGesture = false
            }
            lastEvent = Date()
            guard !firedThisGesture, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }

            // Deltas follow the content; turn them into finger movement whatever the natural scrolling setting
            let fingerDelta = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            accumulated += fingerDelta * (event.hasPreciseScrollingDeltas ? 1 : 8)
            if abs(accumulated) >= threshold {
                firedThisGesture = true
                action(accumulated < 0 ? .left : .right)
            }
        }
    }
}

private struct ScrollMonitor: NSViewRepresentable {
    let direction: PanDirection
    let enabled: Bool
    let threshold: CGFloat
    let action: (CGFloat, NSEvent.Phase) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.installMonitor(on: view)
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(enabled: enabled, action: action)
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.removeMonitor() }

    func makeCoordinator() -> Coordinator {
        Coordinator(direction: direction, enabled: enabled, threshold: threshold, action: action)
    }

    @MainActor final class Coordinator: NSObject {
        private let direction: PanDirection
        private let threshold: CGFloat
        private var action: (CGFloat, NSEvent.Phase) -> Void
        private var enabled: Bool
        private var localMonitor: Any?
        private var accumulated: CGFloat = 0
        private var active = false
        private var endTask: Task<Void, Never>?
        private var endDeadline: ContinuousClock.Instant?
        private var normalizeDirection = Defaults[.normalizeGestureDirection]
        private var defaultsObserver: AnyCancellable?
        private let noiseThreshold: CGFloat = 0.2

        init(direction: PanDirection, enabled: Bool, threshold: CGFloat, action: @escaping (CGFloat, NSEvent.Phase) -> Void) {
            self.direction = direction
            self.enabled = enabled
            self.threshold = threshold
            self.action = action
        }

        func update(enabled: Bool, action: @escaping (CGFloat, NSEvent.Phase) -> Void) {
            self.enabled = enabled
            self.action = action
            if !enabled {
                accumulated = 0
                active = false
                cancelEndTimeout()
            }
        }

        private func cancelEndTimeout() {
            endTask?.cancel()
            endTask = nil
            endDeadline = nil
        }

        private func scheduleEndTimeout() {
            // Refresh the deadline; a single task re-checks it instead of one task per event.
            endDeadline = .now + .milliseconds(300)
            guard endTask == nil else { return }
            endTask = Task { @MainActor in
                // If no new scroll event arrives within this window, consider the gesture ended.
                while let deadline = endDeadline, deadline > .now {
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    guard !Task.isCancelled else { return }
                }
                endTask = nil
                endDeadline = nil
                if active {
                    action(accumulated.magnitude, .ended)
                } else {
                    action(0, .ended)
                }
                active = false
                accumulated = 0
            }
        }

        func installMonitor(on view: NSView) {
            removeMonitor()

            normalizeDirection = Defaults[.normalizeGestureDirection]
            defaultsObserver = Defaults.publisher(.normalizeGestureDirection)
                .sink { change in
                    let newValue = change.newValue
                    Task { @MainActor [weak self] in self?.normalizeDirection = newValue }
                }

            // Local monitor for normal in-window scroll events.
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self, weak view] event in
                guard let self = self, event.window === view?.window else { return event }
                if PanGestureScrollRouting.targetsScrollView(event) {
                    self.cancelScrollGesture()
                    return event
                }
                self.handleScroll(event)
                return event
            }
        }

        private func cancelScrollGesture() {
            endTask?.cancel()
            endTask = nil
            if active { action(0, .ended) }
            accumulated = 0
            active = false
        }

        func removeMonitor() {
            if let lm = localMonitor {
                NSEvent.removeMonitor(lm)
                self.localMonitor = nil
            }

            defaultsObserver = nil
            accumulated = 0
            active = false
            cancelEndTimeout()
        }

        private func handleScroll(_ event: NSEvent) {
            guard enabled else { return }
            if event.phase == .ended || event.momentumPhase == .ended {
                // Explicit end wins; drop the pending timeout so `.ended` fires once.
                cancelEndTimeout()
                if active {
                    action(accumulated.magnitude, .ended)
                } else {
                    action(0, .ended)
                }
                active = false
                accumulated = 0
                return
            }

            // Only consider scroll events that are primarily along the configured axis.
            let absDX = abs(event.scrollingDeltaX)
            let absDY = abs(event.scrollingDeltaY)
            // Require the movement along the gesture axis to be at least 1.5x the orthogonal axis.
            let axisDominanceFactor: CGFloat = 1.5
            let isAxisDominant: Bool = direction.isHorizontal ? (absDX >= axisDominanceFactor * absDY) : (absDY >= axisDominanceFactor * absDX)
            guard isAxisDominant else { return }

            // Determine whether to normalize system deltas to device (physical) direction.
            let deviceDirectionMultiplier: CGFloat = normalizeDirection ? (event.isDirectionInvertedFromDevice ? 1 : -1) : 1

            // Scale non-precise (mouse wheel) scrolling deltas so they feel similar to
            // trackpad gestures.
            let rawDelta = direction.signed(
                deltaX: event.scrollingDeltaX * deviceDirectionMultiplier,
                deltaY: event.scrollingDeltaY * deviceDirectionMultiplier
            )
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 8
            let delta = rawDelta * scale

            guard delta.magnitude > noiseThreshold else {
                scheduleEndTimeout()
                return
            }

            if delta > 0 {
                accumulated += delta
            } else {
                accumulated = 0
            }

            if !active && accumulated >= threshold {
                active = true
                action(accumulated, .began)
            } else if active {
                action(accumulated, .changed)
            }
            // Schedule a timeout to end the gesture if no further scroll events arrive.
            scheduleEndTimeout()
        }
    }
}


// MARK: - Tab swipe

/// Two-finger horizontal trackpad swipe on the open notch switches tabs, one tab per swipe.
/// Fingers moving left goes to the next tab (content moves left), like paging in Safari.
/// Tabs whose content scrolls or swipes sideways (shelf, clipboard, calendar, notes) keep
/// those swipes; there, only swipes over the header row switch tabs.
struct TabSwipeMonitor: NSViewRepresentable {
    /// True while horizontal swipes should go to the media controls (skip track) instead.
    var yieldsToMediaGestures: Bool = false

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(on: view)
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.yieldsToMediaGestures = yieldsToMediaGestures
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.remove() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator {
        private var monitor: Any?
        var yieldsToMediaGestures = false
        private var accumulated: CGFloat = 0
        private var firedThisGesture = false
        private let triggerDistance: CGFloat = 50
        private let headerHeight: CGFloat = 40
        private static let horizontallyScrollingTabs: Set<NotchViews> = [.shelf, .clipboard, .calendar, .notes]

        func install(on view: NSView) {
            remove()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self, weak view] event in
                guard let self, let window = view?.window, event.window === window else { return event }
                self.handle(event, in: window)
                return event
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent, in window: NSWindow) {
            // Trackpad gestures only; ignore momentum so one swipe = one tab.
            guard event.hasPreciseScrollingDeltas, event.momentumPhase == [] else { return }

            if event.phase == .began || event.phase == .mayBegin {
                accumulated = 0
                firedThisGesture = false
            }
            if event.phase == .ended || event.phase == .cancelled {
                accumulated = 0
                firedThisGesture = false
                return
            }
            guard !firedThisGesture, !yieldsToMediaGestures else { return }

            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            guard abs(dx) >= 1.5 * abs(dy) else { return }

            let coordinator = BoringViewCoordinator.shared
            if Self.horizontallyScrollingTabs.contains(coordinator.currentView) {
                let inHeader = NSEvent.mouseLocation.y >= window.frame.maxY - headerHeight
                guard inHeader else { return }
            }

            // Normalize to finger direction: with natural scrolling the delta already follows the fingers.
            let fingerDX = event.isDirectionInvertedFromDevice ? dx : -dx
            accumulated += fingerDX

            if abs(accumulated) >= triggerDistance {
                firedThisGesture = true
                coordinator.selectAdjacentTab(accumulated < 0 ? 1 : -1)
            }
        }
    }
}
