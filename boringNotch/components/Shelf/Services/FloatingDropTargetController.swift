//
//  FloatingDropTargetController.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Defaults

/// The notch drag detector stays responsible for opening the notch itself.
/// This controller decides when a content drag should also open a floating holder beside
/// the pointer. Several holders can be open at once; each stays until it is emptied or closed.
@MainActor
final class FloatingDropTargetController {
    static let shared = FloatingDropTargetController()

    private var shakeDetector = PointerShakeDetector()
    private var holders: [FloatingHolderPanel] = []
    /// The empty holder this drag opened. It closes again unless something is dropped on it.
    private var pendingHolder: FloatingHolderPanel?
    private var trackingContentDrag = false
    private var releaseTask: Task<Void, Never>?

    private var dragSubscription: UUID?
    private var isNotchOpen: () -> Bool = { false }

    private init() {}

    func start(isNotchOpen: @escaping () -> Bool) {
        guard dragSubscription == nil else { return }
        self.isNotchOpen = isNotchOpen
        dragSubscription = DragSession.shared.subscribe(
            onMove: { [weak self] point in
                let sample = PointerSample(point: point, time: ProcessInfo.processInfo.systemUptime)
                Task { @MainActor in
                    self?.handleContentDragMoved(sample)
                }
            },
            onEnd: { [weak self] in
                Task { @MainActor in
                    self?.handleDragEnded()
                }
            }
        )
    }

    func stop() {
        if let dragSubscription {
            DragSession.shared.unsubscribe(dragSubscription)
            self.dragSubscription = nil
        }
        releaseTask?.cancel()
        pendingHolder = nil
        holders.forEach { $0.closeHolder(discarding: true) }
    }

    /// Called from the notch's SwiftUI update. The open notch shows the shelf, so the empty
    /// holder this drag opened goes away; holders that already hold files stay.
    func notchDidOpen() {
        Task { @MainActor [weak self] in
            self?.dismissPendingIfEmpty()
        }
    }

    private func handleContentDragMoved(_ sample: PointerSample) {
        if !trackingContentDrag {
            trackingContentDrag = true
            shakeDetector = PointerShakeDetector(sensitivity: Defaults[.floatingDropTargetShakeSensitivity])
        }

        let shaken = shakeDetector.add(sample)
        if dragTriggerFires(shake: shaken, shiftHeld: Self.shiftIsHeld()) {
            presentHolder(near: sample.point)
        }
    }

    private func handleDragEnded() {
        let wasContentDrag = trackingContentDrag
        trackingContentDrag = false
        shakeDetector.reset()
        guard wasContentDrag else { return }
        scheduleDropReleaseCheck()
    }

    private func dragTriggerFires(shake: Bool, shiftHeld: Bool) -> Bool {
        FloatingDropTargetTriggerPolicy.shouldPresent(
            shelfEnabled: Defaults[.boringShelf],
            floatingDropTargetEnabled: Defaults[.floatingDropTarget],
            notchOpen: isNotchOpen(),
            contentDragActive: true,
            shake: shake,
            shakeTriggerEnabled: Defaults[.floatingDropTargetShakeTrigger],
            shiftHeld: shiftHeld,
            shiftTriggerEnabled: Defaults[.floatingDropTargetShiftTrigger]
        )
    }

    /// A drag owned by another app does not update `NSEvent.modifierFlags`.
    private static func shiftIsHeld() -> Bool {
        let flags = CGEventSource.flagsState(.hidSystemState)
        return NSEvent.ModifierFlags(rawValue: UInt(flags.rawValue)).contains(.shift)
    }

    /// One new holder per drag, up to the limit.
    private func presentHolder(near cursor: CGPoint) {
        guard pendingHolder == nil, holders.count < FloatingHolderLayout.maximumHolders else { return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main else { return }

        releaseTask?.cancel()
        let holder = FloatingHolderPanel()
        holder.onClose = { [weak self] closed in
            self?.holders.removeAll { $0 === closed }
            if self?.pendingHolder === closed { self?.pendingHolder = nil }
        }
        let frame = FloatingHolderLayout.frame(cursor: cursor, screenFrame: screen.frame, avoiding: holders.map(\.frame))
        holders.append(holder)
        pendingHolder = holder
        holder.show(at: frame, growingFrom: FloatingDropTargetPlacement.growthAnchor(cursor: cursor, frame: frame))
        if Defaults[.enableHaptics] {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        Log.shelf.debug("Opened floating holder \(self.holders.count)")
    }

    /// onDrop sets `receivedDrop` on this mouse-up, but that can land after the global monitor.
    /// The notch waits the same 500ms before reading it.
    private func scheduleDropReleaseCheck() {
        releaseTask?.cancel()
        releaseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(dropEventAcknowledgementDelayMilliseconds))
            guard !Task.isCancelled else { return }
            self.dismissPendingIfEmpty()
        }
    }

    private func dismissPendingIfEmpty() {
        guard let holder = pendingHolder else { return }
        pendingHolder = nil
        if FloatingHolderLifecycle.closesWhenDragEnds(receivedDrop: holder.model.receivedDrop, itemCount: holder.model.items.count) {
            holder.closeHolder(discarding: true)
        }
    }
}

enum FloatingHolderLifecycle {
    /// A holder nobody dropped on closes with the drag that opened it. A drop that is still
    /// loading keeps it open; it closes by itself if that load turns out empty.
    static func closesWhenDragEnds(receivedDrop: Bool, itemCount: Int) -> Bool {
        !receivedDrop && itemCount == 0
    }
}

enum FloatingDropTargetTriggerPolicy {
    static func shouldPresent(
        shelfEnabled: Bool,
        floatingDropTargetEnabled: Bool,
        notchOpen: Bool,
        contentDragActive: Bool,
        shake: Bool,
        shakeTriggerEnabled: Bool = true,
        shiftHeld: Bool,
        shiftTriggerEnabled: Bool = true
    ) -> Bool {
        // The open notch already shows the shelf, so a drop target is never stacked beside it.
        guard shelfEnabled, floatingDropTargetEnabled, !notchOpen, contentDragActive else { return false }
        return (shake && shakeTriggerEnabled) || (shiftHeld && shiftTriggerEnabled)
    }
}
