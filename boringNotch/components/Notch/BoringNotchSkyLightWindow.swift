// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  BoringNotchSkyLightWindow.swift
//  boringNotch
//
//  Created by Alexander on 2025-10-20.
//

import Cocoa
import SkyLightWindow
import Defaults
import Combine

extension SkyLightOperator {
    /// Remove the window from the SkyLight space.
    ///
    /// `delegateWindow` uses `SLSSpaceAddWindowsAndRemoveFromSpaces` (flag 7), which removes the
    /// window from ALL its current spaces — including the app's high-level `notchSpace` CGSSpace —
    /// and adds it to the SkyLight space. Undoing that here ONLY removes it from the SkyLight space;
    /// the window is then in no space. The caller (`disableSkyLight`) immediately re-homes it into
    /// `notchSpace` via `CGSSpace.reassert`, restoring the exact membership a fresh window has.
    ///
    /// We deliberately do NOT re-add the window to the active desktop space here: a normal-desktop
    /// 640×210 transparent panel sits in the regular hit-test stack and swallows desktop clicks
    /// across its margins. The high-level `notchSpace` is what isolates it from desktop hit-testing.
    func undelegateWindow(_ window: NSWindow) {
        typealias F_SLSRemoveWindowsFromSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32

        let handler = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW)
        let windowList = [window.windowNumber] as CFArray

        if let SLSRemoveWindowsFromSpaces = unsafeBitCast(
            dlsym(handler, "SLSRemoveWindowsFromSpaces"), to: F_SLSRemoveWindowsFromSpaces?.self) {
            _ = SLSRemoveWindowsFromSpaces(connection, windowList, [space] as CFArray)
        }
    }
}

/// A notch window a text view can claim keyboard input from (PR 1438).
protocol NotchTextInputHosting: AnyObject {
    var keyboardInputOwner: NSTextView? { get set }
}

class BoringNotchSkyLightWindow: NSPanel, CalendarKeyboardFocusProviding, NotchTextInputHosting, ExtensionTabInputHosting {
    /// Native extension tab views claim keyboard focus only while their mount owns input.
    let extensionTabInput = ExtensionTabInputScope()
    /// Level used while the notch is closed: just above the menu bar.
    static let baseLevel: NSWindow.Level = .mainMenu + 3
    /// Level used while the notch is open. Menu bar extras expand their panels at or around
    /// `.popUpMenu`, which sits well above `baseLevel` and would otherwise cover the notch.
    static let expandedLevel: NSWindow.Level = .popUpMenu + 1
    /// Level used, open or closed, while the window's screen shows a full-screen space.
    /// There the app keeps an invisible window at `.mainMenu + 2` over the menu bar row whose
    /// tracking area shows and hides the menu bar and title bar. A notch above it that takes
    /// the pointer makes the app miss the pointer leaving, so the grey menu bar stays down.
    /// Below it, that tracking is never cut. Status items share this level, so the notch is
    /// brought to the front each time it opens.
    static let fullScreenSpaceLevel: NSWindow.Level = .mainMenu + 1
    /// Above ordinary windows. The floating drop target sits one level higher so a drag
    /// that overlaps this window still hits the square. Both stay under `.screenSaver`.
    static let windowLevel: NSWindow.Level = baseLevel

    private var isSkyLightEnabled: Bool = false
    private var isExpanded = false

    override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: backing,
            defer: flag
        )

        configureWindow()
        setupObservers()
        setupClickThrough()
    }

    // MARK: - Click-through outside the visible notch

    /// Where the visible notch is inside this window (top-left origin), reported by ContentView.
    /// The window is always as big as the open notch, so without this its transparent area
    /// swallowed clicks on the menu-bar items next to the notch (#926, #940).
    var visibleNotchFrame: CGRect = .zero {
        didSet { updateClickThrough() }
    }
    private var mouseMonitors: [Any] = []

    private func setupClickThrough() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.updateClickThrough(dragging: event.type == .leftMouseDragged)
        }) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.updateClickThrough(dragging: event.type == .leftMouseDragged)
            return event
        }) {
            mouseMonitors.append(local)
        }
    }

    /// Accepts mouse events only while the pointer is over the visible notch, or anywhere in the
    /// window while something is being dragged (so files can still be dropped on it).
    private func updateClickThrough(dragging: Bool = false) {
        let mouse = NSEvent.mouseLocation
        let inside: Bool
        if dragging || visibleNotchFrame.isEmpty {
            inside = frame.contains(mouse)
        } else {
            let f = visibleNotchFrame
            let onScreen = NSRect(x: frame.minX + f.minX, y: frame.maxY - f.maxY, width: f.width, height: f.height)
            inside = onScreen.insetBy(dx: -6, dy: -6).contains(mouse)
        }
        guard ignoresMouseEvents == inside else { return }
        if inside {
            ignoresMouseEvents = false
        } else {
            // Let the event that left the notch reach SwiftUI first, so hover ends normally.
            DispatchQueue.main.async { [weak self] in self?.ignoresMouseEvents = true }
        }
    }

    deinit {
        mouseMonitors.forEach(NSEvent.removeMonitor)
    }

    private func configureWindow() {
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        isMovable = false
        level = Self.baseLevel
        hasShadow = false
        isReleasedWhenClosed = false

        // Force dark appearance regardless of system setting
        appearance = NSAppearance(named: .darkAqua)

        updateCollectionBehavior()

        // Apply initial sharing type setting
        updateSharingType()
    }

    private func setupObservers() {
        // Listen for changes to the hideFromScreenRecording setting
        Defaults.publisher(.hideFromScreenRecording)
            .sink { [weak self] _ in
                self?.updateSharingType()
            }
            .store(in: &observers)

        Defaults.publisher(.hideNonNotchedFromMissionControl)
            .sink { [weak self] _ in
                self?.updateCollectionBehavior()
            }
            .store(in: &observers)

        NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification, object: self)
            .sink { [weak self] _ in
                self?.updateCollectionBehavior()
            }
            .store(in: &observers)

        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: self)
            .sink { [weak self] _ in
                self?.cleanupObservers()
            }
            .store(in: &observers)
    }

    private func updateCollectionBehavior() {
        var newBehavior: NSWindow.CollectionBehavior = [
            .fullScreenAuxiliary,
            .stationary,
            .canJoinAllSpaces,
            .ignoresCycle
        ]

        let hasNotch = (self.screen?.safeAreaInsets.top ?? 0) > 0

        if Defaults[.hideNonNotchedFromMissionControl] && !hasNotch {
            newBehavior.insert(.transient)
        }

        collectionBehavior = newBehavior
    }

    private func updateSharingType() {
        if Defaults[.hideFromScreenRecording] {
            sharingType = .none
        } else {
            sharingType = .readWrite
        }
    }
    
    // MARK: - Window level

    /// Raises the window above other menu bar extras' expanded panels while the notch is open,
    /// and drops it back to `baseLevel` when it closes so the closed notch keeps its normal
    /// ordering relative to the rest of the system UI. On a full-screen space it stays at
    /// `fullScreenSpaceLevel` instead.
    func observeNotchState(of viewModel: BoringViewModel) {
        let onFullScreenSpace = viewModel.$screenUUID
            .combineLatest(FullscreenMediaDetector.shared.$fullScreenSpaceScreens)
            .map { uuid, screens in uuid.map(screens.contains) ?? false }
            .removeDuplicates()

        viewModel.$notchState
            .map { $0 == .open }
            .removeDuplicates()
            .combineLatest(onFullScreenSpace)
            .sink { [weak self] expanded, onFullScreenSpace in
                self?.updateLevel(expanded: expanded, onFullScreenSpace: onFullScreenSpace)
            }
            .store(in: &observers)
    }

    /// The subscription lives with this window, so rebuilt windows (screen changes, unlock)
    /// do not leave subscriptions behind on the long-lived view model.
    func observeNotchSize(of viewModel: BoringViewModel, onChange: @escaping (CGSize) -> Void) {
        viewModel.$notchSize
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink(receiveValue: onChange)
            .store(in: &observers)
    }

    private func updateLevel(expanded: Bool, onFullScreenSpace: Bool) {
        let newLevel = onFullScreenSpace
            ? Self.fullScreenSpaceLevel
            : (expanded ? Self.expandedLevel : Self.baseLevel)
        let opened = expanded && !isExpanded
        isExpanded = expanded
        guard level != newLevel || opened else { return }
        level = newLevel

        // A level change does not by itself reorder the window above panels that were
        // ordered in front of it at the lower level, nor above status items at the same level.
        if expanded {
            orderFrontRegardless()
        }
    }

    func enableSkyLight() {
        if !isSkyLightEnabled {
            SkyLightOperator.shared.delegateWindow(self)
            isSkyLightEnabled = true
        }
    }

    func disableSkyLight() {
        if isSkyLightEnabled {
            // 1. Remove from the SkyLight space (window is now in no space).
            SkyLightOperator.shared.undelegateWindow(self)
            // 2. Re-home into the app's high-level notchSpace — the exact CGS membership a fresh
            //    window has. This is what stops the transparent margins from swallowing desktop
            //    clicks after unlock. The notchSpace.windows Set still contains us (it was never
            //    mutated on lock), so a plain insert would be a didSet no-op; reassert forces the
            //    raw CGSAddWindowsToSpaces re-add. No window rebuild → no flash.
            NotchSpaceManager.shared.notchSpace.reassert([self])
            isSkyLightEnabled = false
        }
    }

    private var observers: Set<AnyCancellable> = []

    private func cleanupObservers() {
        Task { @MainActor in
            self.observers.forEach { $0.cancel() }
            self.observers.removeAll()
        }
    }

    /// False by default so a click on the notch never activates the app or
    /// steals focus from whatever is frontmost — load-bearing for every
    /// normal interaction (hover-to-open, music controls, OSD). Input-driven
    /// surfaces (text fields, the shelf paste target) flip this on only while
    /// they actually own keyboard focus, and back off the instant they don't —
    /// never left permanently true.
    ///
    /// This is the window class actually instantiated for the notch
    /// (createBoringNotchWindow uses BoringNotchSkyLightWindow, not the
    /// separate, unused BoringNotchWindow class) — an earlier fix targeted
    /// that unused class and silently did nothing.
    var wantsKeyForTextInput = false {
        didSet {
            guard wantsKeyForTextInput != oldValue else { return }
            if wantsKeyForTextInput {
                makeKey()
            }
        }
    }

    private var calendarFocusOwners: Set<ObjectIdentifier> = []
    var wantsKeyForCalendar: Bool { !calendarFocusOwners.isEmpty }

    /// Calendar views release only their own request; notification replies keep text focus.
    func setCalendarFocus(_ requested: Bool, owner: AnyObject) {
        let identifier = ObjectIdentifier(owner)
        if requested { calendarFocusOwners.insert(identifier) }
        else { calendarFocusOwners.remove(identifier) }
        if !wantsKeyForCalendar && !wantsKeyForTextInput && isKeyWindow { resignKey() }
    }

    /// Text view that currently owns keyboard input (daily planning conclusion, PR 1438).
    weak var keyboardInputOwner: NSTextView? {
        didSet {
            if keyboardInputOwner != nil {
                makeKey()
            } else if !wantsKeyForTextInput && !wantsKeyForCalendar && isKeyWindow {
                resignKey()
            }
        }
    }

    override var canBecomeKey: Bool {
        wantsKeyForTextInput || wantsKeyForCalendar || keyboardInputOwner != nil
            || extensionTabInput.allowsKey(in: self)
    }
    override var canBecomeMain: Bool { false }
}
