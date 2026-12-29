//
//  FloatingDropTargetPanel.swift
//  boringNotch
//
//  The window of one floating holder.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Combine
import Defaults
import SwiftUI

/// It must be allowed to become key: a nonactivating panel that refuses key
/// status never receives an in-progress drag.
@MainActor
final class FloatingHolderPanel: NSPanel {
    let model = FloatingHolderModel()
    private let presentation = FloatingHolderPresentation()
    private var itemsCancellable: AnyCancellable?
    private var fadeGeneration = 0
    /// Called when the holder has emptied or the user closed it.
    var onClose: (@MainActor (FloatingHolderPanel) -> Void)?

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: FloatingDropTargetPlacement.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configureWindow()
        contentView = FloatingHolderHostingView(
            rootView: FloatingHolderView(
                model: model,
                presentation: presentation,
                onClose: { [weak self] in self?.closeHolder(discarding: true) }
            )
        )
        contentView?.wantsLayer = true
        contentView?.layer?.cornerRadius = cornerRadiusInsets.opened.bottom
        contentView?.layer?.masksToBounds = true
        itemsCancellable = model.$items
            .map(\.count)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] count in self?.itemCountChanged(count) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show(at frame: CGRect, growingFrom anchor: CGPoint) {
        fadeGeneration += 1
        setFrame(frame, display: true)
        presentation.anchor = UnitPoint(x: anchor.x, y: anchor.y)
        ignoresMouseEvents = false
        alphaValue = 0
        orderFrontRegardless()
        withAnimation(StandardAnimations.open) {
            presentation.isShown = true
        }
        fade(to: 1, completion: nil)
    }

    /// Fades out and leaves the screen. `discarding` drops the holder's temporary copies.
    func closeHolder(discarding: Bool) {
        if discarding { model.discard() }
        ignoresMouseEvents = true
        fadeGeneration += 1
        let generation = fadeGeneration
        withAnimation(StandardAnimations.close) {
            presentation.isShown = false
        }
        fade(to: 0) { [weak self] in
            guard let self, self.fadeGeneration == generation else { return }
            self.orderOut(nil)
            self.onClose?(self)
        }
    }

    private func itemCountChanged(_ count: Int) {
        guard let screen else { return }
        let size = FloatingHolderLayout.size(itemCount: count)
        let next = FloatingDropTargetPlacement.frame(matching: size, currentFrame: frame, screenFrame: screen.visibleFrame)
        withAnimation(BoringAnimations().animation) {
            presentation.size = size
        }
        setFrame(next, display: true, animate: Defaults[.enableOpeningAnimation])
        // Everything was dragged out or kept: nothing left to hold.
        if count == 0, model.receivedDrop {
            closeHolder(discarding: false)
        }
    }

    private func fade(to alpha: CGFloat, completion: (@MainActor () -> Void)?) {
        let duration = Defaults[.enableOpeningAnimation] ? 0.2 / Defaults[.animationSpeedMultiplier] : 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }

    private func configureWindow() {
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        isMovable = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // One level above the notch window, so a drop on an overlapping holder reaches the holder.
        level = BoringNotchSkyLightWindow.windowLevel + 1
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        setAccessibilityTitle(String(localized: "Floating holder"))
    }
}

@Observable
final class FloatingHolderPresentation {
    var isShown = false
    var anchor: UnitPoint = .top
    var size = FloatingDropTargetPlacement.panelSize
}

/// A click on a holder also counts, so a grab does not need a focus click first.
private final class FloatingHolderHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
