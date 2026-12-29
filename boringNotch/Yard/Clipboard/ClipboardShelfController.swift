//
//  ClipboardShelfController.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Defaults
import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    /// No default: a global hotkey is only taken once the user records one.
    static let openClipboardShelf = Self("openClipboardShelf")
}

/// Where the bottom strip sits: along the bottom of the usable screen area (above the Dock).
enum ClipboardShelfPlacement {
    static let height: CGFloat = 214
    static let margin: CGFloat = 12
    static let maxWidth: CGFloat = 1600

    static func frame(in visibleFrame: CGRect) -> CGRect {
        let width = min(visibleFrame.width - margin * 2, maxWidth)
        let height = min(height, visibleFrame.height - margin * 2)
        return CGRect(
            x: (visibleFrame.midX - width / 2).rounded(),
            y: visibleFrame.minY + margin,
            width: width,
            height: height)
    }
}

/// Borderless, non-activating panel like the notch: it can take the keyboard for search and
/// arrow keys without bringing the app forward, so the app you were in stays frontmost and
/// receives the paste.
final class ClipboardShelfPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Opens and closes the bottom strip and drives its keyboard handling.
@MainActor
final class ClipboardShelfController {
    static let shared = ClipboardShelfController()

    private let model = ClipboardBrowserModel(store: .shared)
    private var panel: ClipboardShelfPanel?
    private var keyMonitor: Any?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?
    private var activationObserver: NSObjectProtocol?

    var isVisible: Bool { panel?.isVisible ?? false }

    private init() {}

    /// Registers the recordable shortcut. Call once at launch.
    func installShortcut() {
        KeyboardShortcuts.onKeyDown(for: .openClipboardShelf) { [weak self] in
            Task { @MainActor in self?.toggle() }
        }
    }

    func toggle() {
        isVisible ? close() : show()
    }

    func show() {
        guard Defaults[.clipboardHistoryEnabled] else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }

        let panel = self.panel ?? makePanel()
        self.panel = panel
        model.reset()
        panel.setFrame(ClipboardShelfPlacement.frame(in: screen.visibleFrame), display: false)
        panel.orderFrontRegardless()
        panel.makeKey()
        model.requestSearchFocus()
        installMonitors()
    }

    func close() {
        removeMonitors()
        guard let panel, panel.isVisible else { return }
        model.cancelEditor()
        panel.orderOut(nil)
    }

    private func makePanel() -> ClipboardShelfPanel {
        let panel = ClipboardShelfPanel()
        let root = ClipboardShelfView(
            model: model, store: .shared,
            onActivate: { [weak self] item in self?.activate(item, alreadyCopied: true) },
            onClose: { [weak self] in self?.close() })
        panel.contentView = ClipboardShelfHostingView(rootView: root)
        return panel
    }

    // MARK: Picking an item

    /// Copies the item (unless the card already did), closes the strip and, with
    /// "Paste into the active app" on, presses ⌘V in the app underneath.
    private func activate(_ item: ClipboardItem, alreadyCopied: Bool) {
        if !alreadyCopied { ClipboardActionService.copy(item) }
        Task { @MainActor in
            // Let the card's checkmark show before the strip goes away.
            if alreadyCopied { try? await Task.sleep(for: .milliseconds(180)) }
            close()
            ClipboardActionService.pasteIntoFrontmostApp()
        }
    }

    // MARK: Keyboard and clicks

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel else { return event }
            return self.handleKey(event) ? nil : event
        }
        // A click in another app closes the strip.
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        // So does a click in one of our other windows (the notch, Settings).
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.window !== panel {
                self.close()
            }
            return event
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
    }

    private func removeMonitors() {
        for monitor in [keyMonitor, localClickMonitor, globalClickMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        keyMonitor = nil
        localClickMonitor = nil
        globalClickMonitor = nil
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
    }

    /// True when the strip handled the key.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let action = ClipboardShelfKey.action(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers) else { return false }

        // While a category is being named, Return and Esc belong to that field.
        if model.editor != nil {
            switch action {
            case .close:
                model.cancelEditor()
                model.requestSearchFocus()
                return true
            case .activateSelection:
                model.commitEditor()
                model.requestSearchFocus()
                return true
            default:
                return false
            }
        }

        switch action {
        case .close:
            close()
        case .moveLeft:
            model.moveSelection(by: -1)
        case .moveRight:
            model.moveSelection(by: 1)
        case .first:
            model.selectEdge(last: false)
        case .last:
            model.selectEdge(last: true)
        case .activateSelection:
            guard let item = model.selectedItem else { return true }
            activate(item, alreadyCopied: false)
        case .activateNumber(let number):
            guard let item = model.item(atNumber: number) else { return true }
            activate(item, alreadyCopied: false)
        }
        return true
    }
}

/// Lets the first click on a card act even while the strip is not key.
private final class ClipboardShelfHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
