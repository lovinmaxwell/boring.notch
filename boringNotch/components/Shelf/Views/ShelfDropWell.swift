//
//  ShelfDropWell.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Defaults
import SwiftUI

/// The dashed drop target shared by the notch shelf and the floating panel.
/// The notch shows everything already on the shelf. The floating panel shows only what this drop added.
struct ShelfDropWell: View {
    let dropInteraction: DropInteractionState
    let animation: Animation?
    var showsShelvedItems: Bool
    /// Bumped each time the floating panel is shown, so the previous drop is not still sitting in the well.
    var appearanceSession: Int = 0
    /// Tracks floating preview identity across panel presentations. Nil on the notch shelf.
    var previewSession: FloatingDropTargetPreviewSession? = nil
    var onPreviewEvent: (@MainActor (FloatingDropTargetPreviewEvent) -> Void)? = nil
    /// Compact workspaces use tighter padding and a smaller empty-state label.
    var compact: Bool = false

    @StateObject private var shelfState = ShelfStateViewModel.shared
    @State private var revealedIDs: Set<UUID> = []
    /// Session that produced `revealedIDs`. A newer presentation renders nothing until its own drop resolves.
    @State private var revealedDuring = -1
    @State private var reportedPreviewCount = 0
    @State private var isHoveringClearAll = false
    private let spacing: CGFloat = 8

    private var displayedItems: [ShelfItem] {
        let items = Defaults[.reverseShelfOrdering] ? Array(shelfState.displayItems.reversed()) : shelfState.displayItems
        guard !showsShelvedItems else { return items }
        guard revealedDuring == appearanceSession else { return [] }
        return items.filter { revealedIDs.contains($0.id) }
    }

    var body: some View {
        ShelfQuickLookHost { quickLookService in
            dropChrome(quickLookService: quickLookService)
                .onChange(of: appearanceSession) {
                    revealedIDs = []
                    revealedDuring = -1
                    reportedPreviewCount = 0
                }
                .onChange(of: displayedItems.count) { _, count in
                    reportPreviewCount(count)
                }
        }
    }

    private func dropChrome(quickLookService: QuickLookService) -> some View {
        @Bindable var interaction = dropInteraction

        return RoundedRectangle(cornerRadius: 16)
            .stroke(
                dropInteraction.dragDetectorTargeting
                    ? Color.accentColor.opacity(0.9)
                    : Color.white.opacity(0.1),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
            )
            .overlay {
                ZStack {
                    ShelfBackgroundInteractionView()
                    content(quickLookService: quickLookService)
                        .padding(compact ? 8 : 16)
                }
            }
            .transaction { transaction in
                transaction.animation = animation
            }
            .overlay(alignment: .topTrailing) {
                // Clearing removes stored items only; linked folder items stay.
                if showsShelvedItems && !shelfState.items.isEmpty {
                    clearAllButton(quickLookService: quickLookService)
                        .padding(8)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.2), value: shelfState.items.isEmpty)
            .onDrop(of: ShelfDropService.supportedContentTypes, isTargeted: $interaction.dragDetectorTargeting) { providers in
                handleDrop(providers: providers)
            }
            .onAppear {
                // The floating panel is created at launch. Validating bookmarks belongs to the notch shelf.
                guard showsShelvedItems else { return }
                shelfState.cleanupInvalidItems()
                shelfState.refreshLinkedItems()
            }
    }

    @ViewBuilder
    private func content(quickLookService: QuickLookService) -> some View {
        @Bindable var interaction = dropInteraction

        if displayedItems.isEmpty {
            emptyDropContent
        } else if showsShelvedItems {
            ScrollView(.horizontal) {
                LazyHStack(spacing: spacing) {
                    itemViews(quickLookService: quickLookService)
                }
            }
            .padding(-spacing)
            .scrollIndicators(.never)
            .onDrop(of: ShelfDropService.supportedContentTypes, isTargeted: $interaction.dragDetectorTargeting) { providers in
                handleDrop(providers: providers)
            }
        } else if displayedItems.count > FloatingDropTargetPlacement.visibleItemLimit {
            ScrollView(.horizontal) {
                itemRow(quickLookService: quickLookService)
            }
            .scrollIndicators(.never)
        } else {
            itemRow(quickLookService: quickLookService)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private func itemRow(quickLookService: QuickLookService) -> some View {
        HStack(spacing: spacing) {
            itemViews(quickLookService: quickLookService)
        }
        .animation(animation, value: displayedItems.map(\.id))
    }

    private func itemViews(quickLookService: QuickLookService) -> some View {
        ForEach(displayedItems) { item in
            ShelfItemView(
                item: item,
                quickLookService: quickLookService,
                dropInteraction: dropInteraction
            )
        }
    }

    private var emptyDropContent: some View {
        VStack(spacing: compact ? 6 : 10) {
            Image(systemName: "tray.and.arrow.down")
                .symbolVariant(.fill)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white, .gray)
                .imageScale(.large)

            Text(showsShelvedItems ? "Drop files here or paste" : "Drop files here")
                .foregroundStyle(.gray)
                .font(.system(compact ? .callout : .title3, design: .rounded))
                .fontWeight(.medium)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            // Click-to-add only on the notch shelf; the floating panel exists for drags.
            guard showsShelvedItems else { return }
            presentFilePicker()
        }
    }

    private func presentFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.title = "Add to Shelf"
        panel.message = "Choose files or folders to add to the shelf"

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        let providers = panel.urls.map { NSItemProvider(contentsOf: $0) ?? NSItemProvider() }
        dropInteraction.dropEvent = true
        shelfState.load(providers)
    }

    private func clearAllButton(quickLookService: QuickLookService) -> some View {
        Button {
            clearAllFiles(quickLookService: quickLookService)
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHoveringClearAll ? Color.red : Color.white.opacity(0.65))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(isHoveringClearAll ? Color.red.opacity(0.18) : Color.black.opacity(0.65))
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isHoveringClearAll ? Color.red.opacity(0.45) : Color.white.opacity(0.12),
                                    lineWidth: 1
                                )
                        )
                )
                .scaleEffect(isHoveringClearAll ? 1.06 : 1.0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.smooth(duration: 0.2)) {
                isHoveringClearAll = hovering
            }
        }
        .help("Clear all files")
        .accessibilityLabel("Clear all files")
    }

    private func clearAllFiles(quickLookService: QuickLookService) {
        isHoveringClearAll = false
        if quickLookService.isQuickLookOpen {
            quickLookService.hide()
        }
        withAnimation(.smooth(duration: 0.2)) {
            ShelfActionService.removeAll()
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !ShelfSelectionModel.shared.isDragging else { return false }
        dropInteraction.dropEvent = true
        if showsShelvedItems {
            shelfState.load(providers)
        } else {
            revealDroppedItems(from: providers)
        }
        return true
    }

    /// The floating well shows only this drop. A load that finishes after the panel is shown
    /// again, or after a newer drop, must not write into the well.
    private func revealDroppedItems(from providers: [NSItemProvider]) {
        guard let previewSession else { return }
        let token = previewSession.beginDrop()
        onPreviewEvent?(.started)
        shelfState.load(providers) { matched in
            guard previewSession.isCurrent(token) else { return }
            revealedIDs = Set(matched.map(\.id))
            revealedDuring = token.generation
            reportedPreviewCount = matched.count
            onPreviewEvent?(.resolved(itemCount: matched.count))
            // The notch selects the shelf when a drag enters it. A floating drop does not,
            // so select it here only when the shelf actually contains something.
            if !shelfState.isEmpty {
                BoringViewCoordinator.shared.currentView = .shelf
            }
        }
    }

    /// Removal changes the visible count after the drop has already resolved.
    /// The initial resolve reports its own count, so this only follows later changes.
    /// The notch is still closed, so an emptied shelf has to leave the shelf tab itself.
    private func reportPreviewCount(_ count: Int) {
        guard !showsShelvedItems,
              revealedDuring == appearanceSession,
              reportedPreviewCount > 0,
              count != reportedPreviewCount else {
            return
        }
        reportedPreviewCount = count
        onPreviewEvent?(.changed(itemCount: count))
        if shelfState.isEmpty {
            BoringViewCoordinator.shared.currentView = .music
        }
    }
}

private struct ShelfBackgroundInteractionView: NSViewRepresentable {
    func makeNSView(context: Context) -> BackgroundView {
        BackgroundView()
    }

    func updateNSView(_ nsView: BackgroundView, context: Context) {}

    static func dismantleNSView(_ nsView: BackgroundView, coordinator: ()) {
        nsView.releaseKeyboardFocus()
        nsView.stopMonitoring()
    }

    final class BackgroundView: NSView {
        private var mouseMonitor: Any?
        private var keyMonitor: Any?
        private var trackingArea: NSTrackingArea?
        private var keepsKeyboardFocus = false

        override var acceptsFirstResponder: Bool { true }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                releaseKeyboardFocus()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()

            guard let window else { return }

            mouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] event in
                self?.handleMouseDown(event)
                return event
            }

            keyMonitor = NSEvent.addLocalMonitorForEvents(
                matching: .keyDown
            ) { [weak self] event in
                guard let self else { return event }
                return self.handleKeyDown(event)
            }

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidResignKey(_:)),
                name: NSWindow.didResignKeyNotification,
                object: window
            )

            Task { @MainActor [weak self] in
                self?.requestKeyboardFocusIfPointerInside()
                try? await Task.sleep(for: .milliseconds(150))
                self?.requestKeyboardFocusIfPointerInside()
            }
        }

        @objc private func windowDidResignKey(_ notification: Notification) {
            releaseKeyboardFocus()
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        // The shelf takes keyboard focus on hover, so unhandled keys must not fall through to NSBeep.
        override func keyDown(with event: NSEvent) {}

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let trackingArea = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(trackingArea)
            self.trackingArea = trackingArea
        }

        override func mouseEntered(with event: NSEvent) {
            requestKeyboardFocus()
        }

        override func mouseExited(with event: NSEvent) {
            guard !keepsKeyboardFocus else { return }
            releaseKeyboardFocus()
        }

        private func requestKeyboardFocusIfPointerInside() {
            guard let window, window.isVisible else { return }
            let location = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            guard bounds.contains(location) else { return }
            requestKeyboardFocus()
        }

        func stopMonitoring() {
            if let mouseMonitor {
                NSEvent.removeMonitor(mouseMonitor)
                self.mouseMonitor = nil
            }
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didResignKeyNotification,
                object: nil
            )
        }

        func releaseKeyboardFocus() {
            keepsKeyboardFocus = false
            guard let window = window as? BoringNotchSkyLightWindow else { return }
            if window.firstResponder === self {
                window.makeFirstResponder(nil)
            }
            if window.isKeyWindow {
                window.resignKey()
            }
            window.wantsKeyForTextInput = false
        }

        private func requestKeyboardFocus() {
            guard let window = window as? BoringNotchSkyLightWindow else { return }
            window.wantsKeyForTextInput = true
            if !window.isKeyWindow {
                window.makeKey()
            }
            if window.firstResponder !== self {
                window.makeFirstResponder(self)
            }
        }

        private func handleMouseDown(_ event: NSEvent) {
            guard let window, event.window === window else { return }

            guard bounds.contains(convert(event.locationInWindow, from: nil)) else {
                if event.type == .leftMouseDown {
                    releaseKeyboardFocus()
                }
                return
            }

            let contentView = window.contentView
            let isItemClick = contentView.map { view in
                isShelfItemInteraction(view.hitTest(view.convert(event.locationInWindow, from: nil)))
            } ?? false

            if event.type == .rightMouseDown {
                guard !isItemClick else { return }
                showPasteMenu(with: event)
                return
            }

            requestKeyboardFocus()
            keepsKeyboardFocus = true
            guard !isItemClick else { return }

            ShelfSelectionModel.shared.clear()
        }

        private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
            guard let window,
                  event.window === window,
                  window.isKeyWindow,
                  !(window.firstResponder is NSTextView),
                  Self.isPasteShortcut(event),
                  ShelfPasteService.canPaste
            else { return event }

            ShelfPasteService.paste()
            return nil
        }

        private static func isPasteShortcut(_ event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            return modifiers.contains(.command)
                && !modifiers.contains(.shift)
                && !modifiers.contains(.option)
                && !modifiers.contains(.control)
                && event.charactersIgnoringModifiers?.lowercased() == "v"
        }

        private func showPasteMenu(with event: NSEvent) {
            let menu = NSMenu()
            let pasteItem = NSMenuItem(
                title: Strings.paste,
                action: #selector(paste(_:)),
                keyEquivalent: ""
            )
            pasteItem.target = self
            pasteItem.isEnabled = ShelfPasteService.canPaste
            menu.addItem(pasteItem)
            menu.popUp(
                positioning: pasteItem,
                at: convert(event.locationInWindow, from: nil),
                in: self
            )
        }

        @objc func paste(_ sender: Any?) {
            guard ShelfPasteService.canPaste else { return }
            ShelfPasteService.paste()
        }

        private func isShelfItemInteraction(_ hitView: NSView?) -> Bool {
            var view = hitView
            while let currentView = view {
                if currentView is any ShelfItemInteractionSurface {
                    return true
                }
                view = currentView.superview
            }
            return false
        }
    }
}

private struct ShelfQuickLookHost<Content: View>: View {
    @State private var service = QuickLookService()
    @ViewBuilder let content: (QuickLookService) -> Content

    var body: some View {
        content(service)
            .quickLookPresenter(using: service)
    }
}
