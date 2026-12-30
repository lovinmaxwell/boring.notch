//
//  NotchWindowManager.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Extracted from AppDelegate: all notch-window, per-screen view-model and
//  drag-detector lifecycle in one place. AppDelegate keeps app-lifecycle
//  glue (shortcuts, onboarding, termination) and forwards to this manager.
//

import Defaults
import SwiftUI

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
final class NotchWindowManager {
    /// All per-screen state in one value — replaces the parallel
    /// windows/viewModels/dragDetectors dictionaries that previously had
    /// to be mutated in lockstep (a missed mutation leaked observers).
    struct ScreenContext {
        let viewModel: BoringViewModel
        var window: NSWindow?
        var dragDetector: DragDetector?
        // One screen-change observer per window — a single shared token meant
        // only the last-created window kept its drag-detector refresh.
        var screenChangeObserver: Any?
    }

    private(set) var contexts: [String: ScreenContext] = [:] // UUID -> ScreenContext
    private(set) var primaryWindow: NSWindow?
    let primaryViewModel: BoringViewModel
    private var primaryDragDetector: DragDetector?

    private(set) var isScreenLocked: Bool = false
    private var windowScreenDidChangeObserver: Any?
    private var previousScreens: [NSScreen]?

    init(camera: CameraModel) {
        // Migrate saved heights before the initial view model reads notch sizing.
        LegacyNonNotchHeightMigration.applyIfNeeded()
        primaryViewModel = BoringViewModel(camera: camera)
    }

    // MARK: - Public lookups (preserve AppDelegate's old API shape)

    var windows: [String: NSWindow] {
        contexts.compactMapValues { $0.window }
    }

    var viewModels: [String: BoringViewModel] {
        contexts.mapValues { $0.viewModel }
    }

    var window: NSWindow? { primaryWindow }

    var isAnyNotchOpen: Bool {
        primaryViewModel.notchState == .open
            || contexts.values.contains { $0.viewModel.notchState == .open }
    }

    // MARK: - Screen lock / unlock

    func screenLocked() {
        isScreenLocked = true
        let coordinator = BoringViewCoordinator.shared
        let wantLockShowcase = Defaults[.enableUnlockAnimation]
            && !coordinator.firstLaunch
            && !coordinator.helloAnimationRunning

        if Defaults[.showOnLockScreen] || wantLockShowcase {
            // 1. Lock down BEFORE the notch is presented over the lock screen, so there's never
            //    a frame where a live, openable notch shows: this gates open(), renders only the
            //    lock (+ soundwave), and force-closes any open notch.
            withAnimation(.smooth(duration: 0.4)) {
                coordinator.screenLocked = true
                primaryViewModel.close()
                contexts.values.forEach { $0.viewModel.close() }
            }
            // 2. Kill AppKit-level mouse routing + tear down the global drag-to-open monitors.
            setNotchWindowsIgnoreMouse(true)
            cleanupDragDetectors()
            // 3. Present the notch over the lock screen.
            enableSkyLightOnAllWindows()
        } else {
            // Feature off and not showing on the lock screen → destroy the notch.
            coordinator.screenLocked = false
            cleanupWindows()
        }
    }

    func screenUnlocked() {
        isScreenLocked = false
        let coordinator = BoringViewCoordinator.shared

        // True iff screenLocked() kept the notch window alive over the lock screen. If so it is
        // moved back to the desktop space; otherwise it was destroyed on lock and is rebuilt.
        let windowWasKeptAlive = coordinator.screenLocked

        // 1. Re-enable interactivity FIRST so the morph runs on a live, controllable notch.
        setNotchWindowsIgnoreMouse(false)

        // 2. Clear lock state and hand off to the open morph atomically.
        let willMorph = Defaults[.enableUnlockAnimation]
            && !coordinator.firstLaunch
            && !coordinator.helloAnimationRunning
        if willMorph {
            withAnimation(.smooth(duration: 0.45)) {
                coordinator.unlockAnimationRunning = true
                coordinator.screenLocked = false
            }
            UnlockSoundPlayer.shared.playIfEnabled()
        } else {
            coordinator.screenLocked = false
        }

        // 3. The kept-alive window was SkyLight-delegated and would swallow desktop clicks under
        //    the notch; once the morph is over, swap it for a pristine window.
        if windowWasKeptAlive {
            disableSkyLightOnAllWindows()
            let swapDelay: Double = willMorph ? 2.4 : 0.3
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(swapDelay))
                self.seamlesslyRebuildNotchWindows()
            }
        } else {
            adjustWindowPosition(changeAlpha: true)
        }

        // 4. Rebuild the drag detectors torn down on lock.
        setupDragDetectors()
    }

    /// Safety net: the screen woke without an unlock event (sleep/wake with no password), so the
    /// notch must not stay delegated to the SkyLight space above other apps.
    func screenWoke() {
        let coordinator = BoringViewCoordinator.shared
        guard !isScreenLocked, coordinator.screenLocked else { return }
        coordinator.screenLocked = false
        setNotchWindowsIgnoreMouse(false)
        disableSkyLightOnAllWindows()
        setupDragDetectors()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.3))
            self.seamlesslyRebuildNotchWindows()
        }
    }

    /// While locked, make the notch window(s) ignore mouse events so clicks/hover route straight
    /// to the lock screen behind — belt-and-suspenders to SwiftUI's `allowsHitTesting`.
    private func setNotchWindowsIgnoreMouse(_ ignore: Bool) {
        if Defaults[.displayMode].isPerDisplay {
            contexts.values.forEach { $0.window?.ignoresMouseEvents = ignore }
        } else {
            primaryWindow?.ignoresMouseEvents = ignore
        }
    }

    /// Retire each SkyLight-tainted notch window by moving its live content onto a brand-new,
    /// never-delegated window, bridged by a snapshot so no frame is blank (PR 1346).
    ///
    /// SkyLight delegation on lock leaves server-side state on the window that survives
    /// undelegation; its transparent margins then swallow desktop clicks under the notch. A
    /// fresh window is the reliable cure. The live NSHostingView is reused so animations keep
    /// their phase, and a static snapshot sits beneath it while its surface re-hosts.
    private func seamlesslyRebuildNotchWindows() {
        func snapshotView(of view: NSView) -> NSImageView {
            let bounds = view.bounds
            let imageView = NSImageView(frame: bounds)
            imageView.imageScaling = .scaleNone
            imageView.wantsLayer = true
            imageView.autoresizingMask = [.width, .height]
            if bounds.width > 0, bounds.height > 0, let rep = view.bitmapImageRepForCachingDisplay(in: bounds) {
                view.cacheDisplay(in: bounds, to: rep)
                let image = NSImage(size: bounds.size)
                image.addRepresentation(rep)
                imageView.image = image
            }
            return imageView
        }

        func bridgeReparent(from oldWindow: NSWindow, bind viewModel: BoringViewModel, on screen: NSScreen)
            -> (window: NSWindow, observer: Any, snapshot: NSImageView)?
        {
            guard let liveView = oldWindow.contentView else { return nil }

            let created = createBoringNotchWindow(for: screen, with: viewModel, installContentView: false)
            let newWindow = created.window
            newWindow.alphaValue = 1
            let frame = screen.frame
            newWindow.setFrameOrigin(NSPoint(
                x: frame.origin.x + (frame.width / 2) - newWindow.frame.width / 2,
                y: frame.origin.y + frame.height - newWindow.frame.height
            ))

            let container = NotchPassthroughContainerView(frame: NSRect(origin: .zero, size: newWindow.frame.size))
            container.wantsLayer = true
            container.autoresizesSubviews = true
            let snapshot = snapshotView(of: liveView)
            snapshot.frame = container.bounds
            container.addSubview(snapshot)
            newWindow.contentView = container

            newWindow.orderFrontRegardless()
            NotchSpaceManager.shared.notchSpace.windows.insert(newWindow)
            container.layoutSubtreeIfNeeded()
            newWindow.displayIfNeeded()
            CATransaction.flush()

            liveView.frame = container.bounds
            liveView.autoresizingMask = [.width, .height]
            container.addSubview(liveView, positioned: .above, relativeTo: snapshot)
            liveView.layoutSubtreeIfNeeded()
            liveView.layer?.layoutIfNeeded()
            CATransaction.flush()
            return (newWindow, created.screenChangeObserver, snapshot)
        }

        func finish(old: NSWindow, snapshot: NSImageView) {
            NSDisableScreenUpdates()
            old.orderOut(nil)
            NotchSpaceManager.shared.notchSpace.windows.remove(old)
            old.close()
            snapshot.removeFromSuperview()
            NSEnableScreenUpdates()
        }

        var pending: [(old: NSWindow, snapshot: NSImageView)] = []
        if Defaults[.displayMode].isPerDisplay {
            for uuid in Array(contexts.keys) {
                guard let context = contexts[uuid],
                      let oldWindow = context.window,
                      let screen = oldWindow.screen ?? NSScreen.screen(withUUID: uuid),
                      let replaced = bridgeReparent(from: oldWindow, bind: context.viewModel, on: screen)
                else { continue }
                if let observer = context.screenChangeObserver {
                    NotificationCenter.default.removeObserver(observer)
                }
                contexts[uuid]?.window = replaced.window
                contexts[uuid]?.screenChangeObserver = replaced.observer
                pending.append((oldWindow, replaced.snapshot))
            }
        } else if let oldWindow = primaryWindow,
                  let screen = oldWindow.screen
                    ?? NSScreen.screen(withUUID: BoringViewCoordinator.shared.selectedScreenUUID)
                    ?? NSScreen.main,
                  let replaced = bridgeReparent(from: oldWindow, bind: primaryViewModel, on: screen) {
            if let observer = windowScreenDidChangeObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            primaryWindow = replaced.window
            windowScreenDidChangeObserver = replaced.observer
            pending.append((oldWindow, replaced.snapshot))
        }

        guard !pending.isEmpty else { return }
        DispatchQueue.main.async {
            pending.forEach { finish(old: $0.old, snapshot: $0.snapshot) }
            self.setupDragDetectors()
            BoringViewCoordinator.shared.applyOSDSources()
        }
    }

    private func enableSkyLightOnAllWindows() {
        if Defaults[.displayMode].isPerDisplay {
            contexts.values.forEach { context in
                (context.window as? BoringNotchSkyLightWindow)?.enableSkyLight()
            }
        } else {
            (primaryWindow as? BoringNotchSkyLightWindow)?.enableSkyLight()
        }
    }

    private func disableSkyLightOnAllWindows() {
        // Delay disabling SkyLight to avoid flicker during unlock transition
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            await MainActor.run {
                if Defaults[.displayMode].isPerDisplay {
                    contexts.values.forEach { context in
                        (context.window as? BoringNotchSkyLightWindow)?.disableSkyLight()
                    }
                } else {
                    (primaryWindow as? BoringNotchSkyLightWindow)?.disableSkyLight()
                }
            }
        }
    }

    // MARK: - Window lifecycle

    func cleanupWindows(shouldInvert: Bool = false) {
        let shouldCleanupMulti = shouldInvert ? !Defaults[.displayMode].isPerDisplay : Defaults[.displayMode].isPerDisplay

        if shouldCleanupMulti {
            for (uuid, context) in contexts {
                context.window?.close()
                if let window = context.window {
                    NotchSpaceManager.shared.notchSpace.windows.remove(window)
                }
                context.dragDetector?.stopMonitoring()
                if let obs = context.screenChangeObserver {
                    NotificationCenter.default.removeObserver(obs)
                }
                contexts.removeValue(forKey: uuid)
            }
        } else {
            primaryDragDetector?.stopMonitoring()
            primaryDragDetector = nil
            if let window = primaryWindow {
                window.close()
                NotchSpaceManager.shared.notchSpace.windows.remove(window)
            }
            if let obs = windowScreenDidChangeObserver {
                NotificationCenter.default.removeObserver(obs)
                windowScreenDidChangeObserver = nil
            }
            primaryWindow = nil
        }

        // the torn-down notches can't be open anymore
        TabShortcutController.reset()

        // ensure OSD integration reflects the current window state
        BoringViewCoordinator.shared.applyOSDSources()
    }

    /// - Parameter installContentView: when `false`, the window is created bare (no hosting view,
    ///   not ordered front, not in `notchSpace`); the caller supplies the content and ordering.
    ///   See `seamlesslyRebuildNotchWindows`.
    private func createBoringNotchWindow(
        for screen: NSScreen,
        with viewModel: BoringViewModel,
        installContentView: Bool = true
    ) -> (window: NSWindow, screenChangeObserver: Any) {
        let rect = NSRect(x: 0, y: 0, width: windowSize.width, height: windowSize.height)
        let styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel, .utilityWindow, .hudWindow]

        let window = BoringNotchSkyLightWindow(contentRect: rect, styleMask: styleMask, backing: .buffered, defer: false)

        // Enable SkyLight only when screen is locked; a window born during lock must also be
        // non-interactive (no opening the notch on the lock screen).
        if isScreenLocked {
            window.enableSkyLight()
            window.ignoresMouseEvents = true
        } else {
            window.disableSkyLight()
        }

        if installContentView {
            window.contentView = FirstMouseHostingView(
                rootView: ContentView(extensionTabInput: window.extensionTabInput)
                    .environmentObject(viewModel)
            )
        }
        viewModel.onVisibleFrameChange = { [weak window] frame in
            window?.visibleNotchFrame = frame
        }

        // Keep the open notch above other menu bar extras' expanded panels, and below a
        // full-screen app's menu bar tracking window
        window.observeNotchState(of: viewModel)

        // Taller tabs (Apple Notes, stacked-days calendar) grow the window to fit the notch.
        window.observeNotchSize(of: viewModel) { [weak self, weak window] size in
            guard let self, let window else { return }
            self.resizeWindow(window, to: size)
        }

        if installContentView {
            window.orderFrontRegardless()
            NotchSpaceManager.shared.notchSpace.windows.insert(window)
            resizeWindow(window, to: viewModel.notchSize)
        }

        // Observe when the window's screen changes so we can update drag detectors.
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeScreenNotification,
            object: window,
            queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.setupDragDetectors()
                }
        }
        return (window, observer)
    }

    private func resizeWindow(_ window: NSWindow, to notchSize: CGSize) {
        let targetWindowSize = CGSize(
            width: max(windowSize.width, notchSize.width),
            height: max(windowSize.height, notchSize.height + floatingTabStripReservation + shadowPadding)
        )
        guard abs(window.frame.width - targetWindowSize.width) > 0.5
            || abs(window.frame.height - targetWindowSize.height) > 0.5
        else {
            return
        }

        let screen = window.screen
            ?? NSScreen.screen(withUUID: BoringViewCoordinator.shared.selectedScreenUUID)
            ?? NSScreen.main
        guard let screen else { return }

        let frame = NSRect(
            x: screen.frame.midX - targetWindowSize.width / 2,
            y: screen.frame.maxY - targetWindowSize.height,
            width: targetWindowSize.width,
            height: targetWindowSize.height
        )
        window.setFrame(frame, display: true, animate: false)
    }

    private func positionWindow(_ window: NSWindow, on screen: NSScreen, changeAlpha: Bool = false) {
        if changeAlpha {
            window.alphaValue = 0
        }

        if window.frame.size != windowSize {
            window.setContentSize(windowSize)
        }

        let screenFrame = screen.frame
        window.setFrameOrigin(
            NSPoint(
                x: screenFrame.origin.x + (screenFrame.width / 2) - window.frame.width / 2,
                y: screenFrame.origin.y + screenFrame.height - window.frame.height
            ))
        window.alphaValue = 1
    }

    func adjustWindowPosition(changeAlpha: Bool = false) {
        let coordinator = BoringViewCoordinator.shared
        if Defaults[.displayMode].isPerDisplay {
            let notchScreens = NotchDisplaySelection.notchScreens()
            let currentScreenUUIDs = Set(notchScreens.compactMap { $0.displayUUID })

            // Remove windows for screens that no longer exist
            for uuid in contexts.keys where !currentScreenUUIDs.contains(uuid) {
                if let window = contexts[uuid]?.window {
                    window.close()
                    NotchSpaceManager.shared.notchSpace.windows.remove(window)
                }
                contexts[uuid]?.dragDetector?.stopMonitoring()
                if let obs = contexts[uuid]?.screenChangeObserver {
                    NotificationCenter.default.removeObserver(obs)
                }
                contexts.removeValue(forKey: uuid)
            }

            // Create or update windows for every screen that gets a notch
            for screen in notchScreens {
                guard let uuid = screen.displayUUID else { continue }

                if contexts[uuid] == nil {
                    contexts[uuid] = ScreenContext(
                        viewModel: BoringViewModel(screenUUID: uuid, camera: primaryViewModel.camera),
                        window: nil,
                        dragDetector: nil
                    )
                }

                if contexts[uuid]?.window == nil {
                    let viewModel = contexts[uuid]!.viewModel
                    let created = createBoringNotchWindow(for: screen, with: viewModel)
                    contexts[uuid]?.window = created.window
                    contexts[uuid]?.screenChangeObserver = created.screenChangeObserver
                }

                if let window = contexts[uuid]?.window {
                    let viewModel = contexts[uuid]!.viewModel
                    positionWindow(window, on: screen, changeAlpha: changeAlpha)

                    if viewModel.notchState == .closed {
                        viewModel.close()
                    } else {
                        viewModel.notchSize = notchOpenSize(for: coordinator.tabSelection)
                    }
                }
            }
        } else {
            guard let selectedScreen = singleNotchScreen(), let selectedUUID = selectedScreen.displayUUID else {
                if let window = primaryWindow {
                    window.alphaValue = 0
                }
                return
            }

            coordinator.selectedScreenUUID = selectedUUID

            primaryViewModel.screenUUID = selectedScreen.displayUUID
            primaryViewModel.notchSize = getClosedNotchSize(screenUUID: selectedScreen.displayUUID)

            if primaryWindow == nil {
                let created = createBoringNotchWindow(for: selectedScreen, with: primaryViewModel)
                primaryWindow = created.window
                windowScreenDidChangeObserver = created.screenChangeObserver
            }

            if let window = primaryWindow {
                positionWindow(window, on: selectedScreen, changeAlpha: changeAlpha)

                if primaryViewModel.notchState == .closed {
                    primaryViewModel.close()
                } else {
                    primaryViewModel.notchSize = notchOpenSize(for: coordinator.tabSelection)
                }
            }
        }

        // windows might have been added/removed during the earlier logic –
        // update the OSD subsystems accordingly.
        coordinator.applyOSDSources()
    }

    /// The display the single notch belongs on, in every mode but the per-display ones.
    private func singleNotchScreen() -> NSScreen? {
        let preferredUUID = BoringViewCoordinator.shared.preferredScreenUUID ?? ""
        switch Defaults[.displayMode] {
        case .preferredDisplay:
            return NSScreen.screen(withUUID: preferredUUID)
        case .fallbackIfPreferredUnavailable:
            return NSScreen.screen(withUUID: preferredUUID) ?? NSScreen.main
        case .activeDisplay:
            return NSScreen.main
        case .allDisplays, .chosenDisplays:
            return nil
        }
    }

    func screenConfigurationDidChange() {
        let currentScreens = NSScreen.screens

        let screensChanged =
            currentScreens.count != previousScreens?.count
            || Set(currentScreens.compactMap { $0.displayUUID })
                != Set(previousScreens?.compactMap { $0.displayUUID } ?? [])
            || Set(currentScreens.map { NSStringFromRect($0.frame) })
                != Set(previousScreens?.map { NSStringFromRect($0.frame) } ?? [])

        previousScreens = currentScreens

        if screensChanged {
            DispatchQueue.main.async { [weak self] in
                // Sync notch height with real value if mode is matchRealNotchSize
                syncNotchHeightIfNeeded()

                self?.cleanupWindows()
                self?.adjustWindowPosition()
                self?.setupDragDetectors()
            }
        }
    }

    func noteInitialScreens() {
        previousScreens = NSScreen.screens
    }

    // MARK: - Wake recovery

    /// Rebuilds the notch windows when one is missing, hidden or off its display.
    ///
    /// Windows are otherwise (re)built only on edge events: a screen-parameter change that
    /// differs from the last one seen, or an unlock. Across a long sleep those fire while the
    /// display list is still settling (a placeholder display, a UUID that does not resolve yet),
    /// so the notch was torn down against a transient configuration and no later event rebuilt
    /// it; only relaunching the app brought it back.
    /// - Parameter force: rebuild even when every window looks fine.
    func ensureNotchWindowsVisible(force: Bool = false) {
        // While locked the windows are torn down on purpose or parked over the lock screen;
        // the unlock restores them.
        guard !isScreenLocked, force || !notchWindowsAreShowing() else { return }
        syncNotchHeightIfNeeded()
        cleanupWindows()
        adjustWindowPosition(changeAlpha: true)
        setupDragDetectors()
        previousScreens = NSScreen.screens
    }

    private func notchWindowsAreShowing() -> Bool {
        if Defaults[.displayMode].isPerDisplay {
            let screens = NotchDisplaySelection.notchScreens().compactMap { screen in screen.displayUUID.map { ($0, screen) } }
            guard Set(contexts.keys) == Set(screens.map(\.0)) else { return false }
            return screens.allSatisfy { uuid, screen in isShowing(contexts[uuid]?.window, on: screen) }
        }
        // No display for the notch right now (preferred display unplugged): nothing to repair.
        guard let screen = singleNotchScreen(), screen.displayUUID != nil else { return true }
        return isShowing(primaryWindow, on: screen)
    }

    /// Ordered in, not transparent, top-centred on `screen`, and drawn by the window server.
    /// AppKit keeps reporting a window visible when the window server stops drawing it, e.g.
    /// one left only in a hidden space; the window list then omits it or drops its on-screen
    /// flag (it still lists windows hidden from screen recording).
    private func isShowing(_ window: NSWindow?, on screen: NSScreen) -> Bool {
        guard let window, window.isVisible, window.alphaValue > 0,
              window.screen?.displayUUID == screen.displayUUID,
              abs(window.frame.maxY - screen.frame.maxY) <= 1,
              abs(window.frame.midX - screen.frame.midX) <= 1
        else { return false }
        let entry = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber))
            as? [[String: Any]])?.first
        return entry?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    // MARK: - Drag detection

    func cleanupDragDetectors() {
        primaryDragDetector?.stopMonitoring()
        primaryDragDetector = nil
        for uuid in contexts.keys {
            contexts[uuid]?.dragDetector?.stopMonitoring()
            contexts[uuid]?.dragDetector = nil
        }
    }

    func setupDragDetectors() {
        cleanupDragDetectors()

        guard Defaults[.expandedDragDetection] else { return }

        if Defaults[.displayMode].isPerDisplay {
            for screen in NotchDisplaySelection.notchScreens() {
                setupDragDetectorForScreen(screen)
            }
        } else {
            let preferredScreen: NSScreen? = primaryWindow?.screen
                ?? NSScreen.screen(withUUID: BoringViewCoordinator.shared.selectedScreenUUID)
                ?? NSScreen.main

            if let screen = preferredScreen {
                setupDragDetectorForScreen(screen)
            }
        }
    }

    private func setupDragDetectorForScreen(_ screen: NSScreen) {
        guard let uuid = screen.displayUUID else { return }
        // Per-display detectors belong to windows created by adjustWindowPosition.
        guard !Defaults[.displayMode].isPerDisplay || contexts[uuid]?.window != nil else { return }

        let screenFrame = screen.frame
        let notchHeight = CGFloat(Defaults[.expandedDragDetectionHeight])
        let notchWidth = openNotchSize.width

        // Create notch region at the top-center of the screen where an open notch would occupy
        let notchRegion = CGRect(
            x: screenFrame.midX - notchWidth / 2,
            y: screenFrame.maxY - notchHeight,
            width: notchWidth,
            height: notchHeight
        )

        let detector = DragDetector(notchRegion: notchRegion, screenFrame: screenFrame)

        detector.onDragEntersNotchRegion = { [weak self] in
            Task { @MainActor in
                self?.handleDragEntersNotchRegion(onScreen: screen)
            }
        }

        if Defaults[.displayMode].isPerDisplay {
            contexts[uuid]?.dragDetector = detector
        } else {
            primaryDragDetector = detector
        }
        detector.startMonitoring()
    }

    private func handleDragEntersNotchRegion(onScreen screen: NSScreen) {
        guard Defaults[.boringShelf] else { return }
        guard let uuid = screen.displayUUID else { return }

        let coordinator = BoringViewCoordinator.shared
        if Defaults[.displayMode].isPerDisplay, let viewModel = contexts[uuid]?.viewModel {
            if viewModel.open() {
                coordinator.currentView = .shelf
                viewModel.shelfOpenedByDrag = true
            }
        } else if !Defaults[.displayMode].isPerDisplay, let windowScreen = primaryWindow?.screen, screen == windowScreen {
            if primaryViewModel.open() {
                coordinator.currentView = .shelf
                primaryViewModel.shelfOpenedByDrag = true
            }
        }
    }

    // MARK: - Initial setup

    /// Creates the windows for the current configuration (previously inlined
    /// in applicationDidFinishLaunching).
    func prepareInitialWindows() {
        if !Defaults[.displayMode].isPerDisplay {
            let viewModel = primaryViewModel
            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let created = createBoringNotchWindow(for: screen, with: viewModel)
                primaryWindow = created.window
                windowScreenDidChangeObserver = created.screenChangeObserver
            }
            adjustWindowPosition(changeAlpha: true)
        } else {
            adjustWindowPosition(changeAlpha: true)
        }

        setupDragDetectors()
        noteInitialScreens()
    }

    func togglePopover(_ sender: Any?) {
        if primaryWindow?.isVisible == true {
            primaryWindow?.orderOut(nil)
        } else {
            primaryWindow?.orderFrontRegardless()
        }
    }

    func cleanup() {
        cleanupDragDetectors()
        cleanupWindows()
    }
}

/// A notch-window content view that never claims a click for itself. It only returns hits on its
/// subviews (the live notch hosting view); a point that lands on nothing but the container returns
/// `nil`, so the transparent margins pass desktop clicks through exactly as when the
/// `NSHostingView` is the window's content view. Used by `seamlesslyRebuildNotchWindows`.
final class NotchPassthroughContainerView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}
