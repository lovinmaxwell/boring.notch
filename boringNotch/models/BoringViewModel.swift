//
//  BoringViewModel.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Combine
import Defaults
import SwiftUI

final class BoringViewModel: NSObject, ObservableObject {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var detector = FullscreenMediaDetector.shared
    @ObservedObject var menuBarCollisionDetector = MenuBarCollisionDetector.shared

    let animationLibrary: BoringAnimations = .init()
    let animation: Animation?
    let dropInteraction = DropInteractionState()

    @Published private(set) var notchState: NotchState = .closed

    var cancellables: Set<AnyCancellable> = []

    /// The closed notch hides here: a full-screen app hides the notch (`fullscreenHiding`) and
    /// nothing allowed over full-screen apps is showing.
    @Published var hideOnClosed: Bool = true
    /// A full-screen app on this display hides the closed notch, per the full-screen setting.
    @Published private(set) var fullscreenHiding: Bool = true
    /// Set by the notch view while it shows content the user lets through over full-screen apps.
    @Published var showsFullscreenAllowedContent: Bool = false
    @Published var menuBarCollisionDetected: Bool = false
    @Published var idleNotchCoversMenuBar: Bool = false

    @Published var edgeAutoOpenActive: Bool = false
    /// True while the notch is open because a file drag opened it on the
    /// Shelf. Compact mode has no tab bar, so this is the only way it shows
    /// the Shelf; cleared on close so ordinary hovers still show the player.
    @Published var shelfOpenedByDrag: Bool = false
    @Published var isHoveringCalendar: Bool = false
    @Published var isHoveringTodos: Bool = false
    /// Scrolling untimed lyrics must not count as a swipe on the notch.
    @Published var isHoveringLyrics: Bool = false
    /// Keeps the open notch alive while a popover is showing.
    @Published var isPopoverActive: Bool = false
    /// Set while the Spotify queue popover closes because a track was picked, so the
    /// notch stays open to show the new track instead of closing with the popover.
    var isDismissingPopoverForPlayback: Bool = false
    @Published private(set) var isScrollGestureActive: Bool = false

    private var scrollGestureSuppressionTokens: Set<UUID> = []

    /// Whether the music app was closed when the notch opened. Only the app coming back
    /// clears it, so the player can appear but never disappear while the notch is open.
    /// Always false while `hidePlayerWhenAppClosed` is off.
    @Published private(set) var isMusicAppClosed: Bool = false
    private var musicAppObserver: AnyCancellable?

    @Published var screenUUID: String? {
        didSet { screenMetrics = nil }
    }

    @Published var notchSize: CGSize = getClosedNotchSize()
    /// Called with where the visible notch is in its window (top-left origin), so the window
    /// can let clicks through everywhere else.
    var onVisibleFrameChange: ((CGRect) -> Void)?
    @Published var closedNotchSize: CGSize = getClosedNotchSize()

    let camera: CameraModel

    private var clickOutsideMonitor: Any?

    deinit {
        destroy()
    }

    func destroy() {
        removeClickOutsideMonitor()
        cancellables.forEach { $0.cancel() }
        cancellables.removeAll()
        let id = ObjectIdentifier(self)
        Task { @MainActor in NotchAudioVisibility.shared.remove(id) }
    }

    init(screenUUID: String? = nil, camera: CameraModel) {
        animation = animationLibrary.animation
        self.camera = camera
        self.screenUUID = screenUUID

        super.init()

        notchSize = getClosedNotchSize(screenUUID: screenUUID)
        closedNotchSize = notchSize

        setupDetectorObserver()
        setupAudioVisibilityReport()
        setupMenuBarCollisionObserver()
        setupContentSizeObserver()

        // Touched first so its observer runs before ours: we must invalidate after its rebuild.
        _ = NSScreenUUIDCache.shared
        NotificationCenter.default
            .publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.screenMetrics = nil }
            .store(in: &cancellables)
    }

    /// Closes the open notch when the user clicks anywhere outside it (opt-in).
    /// A global monitor only sees clicks delivered to other apps, so clicks in the
    /// notch or the Settings window never reach it.
    private func installClickOutsideMonitor() {
        guard clickOutsideMonitor == nil, Defaults[.closeNotchOnClickOutside] else { return }
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.notchState == .open, !self.isMouseHovering() else { return }
                self.close()
            }
        }
    }

    private func removeClickOutsideMonitor() {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }

    /// Waits for the closed music app to come back, so the player can reappear.
    private func observeMusicAppReturn() {
        let appLaunched = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .map { _ in () }
        // Now Playing only learns its app once something plays.
        let playbackStarted = MusicManager.shared.$isPlaying
            .filter { $0 }
            .map { _ in () }

        musicAppObserver = appLaunched
            .merge(with: playbackStarted)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self, self.isMusicAppClosed, MusicManager.shared.isMusicAppRunning else { return }
                self.musicAppObserver = nil
                withAnimation(.smooth) {
                    self.isMusicAppClosed = false
                }
            }
    }

    private func setupDetectorObserver() {
        // Publisher for the user’s fullscreen detection setting
        let enabledPublisher = Defaults
            .publisher(.hideNotchOption)
            .map(\.newValue)
            .map { $0 != .never }
            .removeDuplicates()

        // Publisher for the current screen UUID (non-nil, distinct)
        let screenPublisher = $screenUUID
            .compactMap { $0 }
            .removeDuplicates()

        // Publisher for fullscreen status dictionary
        let fullscreenStatusPublisher = detector.$fullscreenStatus
            .removeDuplicates()

        // Combine all three: screen UUID, fullscreen status, and enabled setting
        Publishers.CombineLatest3(screenPublisher, fullscreenStatusPublisher, enabledPublisher)
            .map { screenUUID, fullscreenStatus, enabled in
                let isFullscreen = fullscreenStatus[screenUUID] ?? false
                return enabled && isFullscreen
            }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] shouldHide in
                self?.fullscreenHiding = shouldHide
            }
            .store(in: &cancellables)

        Publishers.CombineLatest($fullscreenHiding, $showsFullscreenAllowedContent.removeDuplicates())
            .map { hiding, allowed in hiding && !allowed }
            .removeDuplicates()
            .sink { [weak self] shouldHide in
                withAnimation(.smooth) {
                    self?.hideOnClosed = shouldHide
                }
            }
            .store(in: &cancellables)
    }

    /// Real-time audio capture pauses while every notch is closed and hidden by a full-screen app.
    private func setupAudioVisibilityReport() {
        let id = ObjectIdentifier(self)
        Publishers.CombineLatest($hideOnClosed, $notchState)
            .map { hidden, state in hidden && state == .closed }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { hidden in
                MainActor.assumeIsolated {
                    NotchAudioVisibility.shared.report(id, hidden: hidden)
                }
            }
            .store(in: &cancellables)
    }

    private func setupMenuBarCollisionObserver() {
        menuBarCollisionDetector.$idleCoveringScreens
            .combineLatest($screenUUID)
            .map { covering, uuid in uuid.map(covering.contains) ?? false }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] covers in
                withAnimation(.smooth) {
                    self?.idleNotchCoversMenuBar = covers
                }
            }
            .store(in: &cancellables)

        let behaviorPublisher = Defaults
            .publisher(.menuBarCollisionBehavior)
            .map(\.newValue)
            .map { $0 != .off }
            .removeDuplicates()

        let screenPublisher = $screenUUID
            .compactMap { $0 }
            .removeDuplicates()

        let collisionPublisher = menuBarCollisionDetector.$collidingScreens
            .removeDuplicates()

        Publishers.CombineLatest3(screenPublisher, collisionPublisher, behaviorPublisher)
            .map { screenUUID, collidingScreens, enabled in
                enabled && (collidingScreens[screenUUID] ?? false)
            }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isColliding in
                withAnimation(.smooth) {
                    self?.menuBarCollisionDetected = isColliding
                }
            }
            .store(in: &cancellables)
    }

    private struct ScreenMetrics {
        let screen: NSScreen?
        let safeAreaTop: CGFloat
    }

    /// Cleared on `screenUUID` change and on screen parameter changes; the properties below
    /// are read ~20x per ContentView body pass.
    private var screenMetrics: ScreenMetrics?

    private var metrics: ScreenMetrics {
        if let screenMetrics { return screenMetrics }
        let screen = screenUUID.flatMap { NSScreen.screen(withUUID: $0) }
        let metrics = ScreenMetrics(screen: screen, safeAreaTop: screen?.safeAreaInsets.top ?? 0)
        screenMetrics = metrics
        return metrics
    }

    // Computed property for effective notch height
    var effectiveClosedNotchHeight: CGFloat {
        let noNotchAndFullscreen = hideOnClosed && metrics.safeAreaTop <= 0
        return noNotchAndFullscreen ? 0 : closedNotchSize.height
    }

    /// Whether the current screen has a notch (safe area top inset > 0)
    var hasNotch: Bool {
        guard metrics.screen != nil else {
            return (NSScreen.main?.safeAreaInsets.top ?? 0) > 0
        }
        return metrics.safeAreaTop > 0
    }

    var chinHeight: CGFloat {
        if !Defaults[.hideTitleBar] {
            return 0
        }

        guard let currentScreen = metrics.screen else {
            return 0
        }

        if notchState == .open { return 0 }

        let menuBarHeight = currentScreen.frame.maxY - currentScreen.visibleFrame.maxY
        let currentHeight = effectiveClosedNotchHeight

        if currentHeight == 0 { return 0 }

        return max(0, menuBarHeight - currentHeight)
    }

    func toggleCameraPreview() {
        switch camera.state {
        case .running, .interrupted:
            camera.stopSession()
        case .stopped, .unavailable, .failed:
            if camera.cameraAvailable {
                camera.startSession()
            }

        case .permissionDenied:
            DispatchQueue.main.async {
                NSApp.applyDockIconPreference()
                NSApp.activate(ignoringOtherApps: true)

                let alert = NSAlert()
                alert.messageText = NSLocalizedString("Camera Access Required", comment: "Camera permission alert title")
                alert.informativeText = NSLocalizedString("Please allow camera access in System Settings.", comment: "Camera permission alert message")
                alert.addButton(withTitle: NSLocalizedString("Open Settings", comment: "Button title that opens app or system settings"))
                alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel button title"))

                if alert.runModal() == .alertFirstButtonReturn {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }

                NSApp.applyDockIconPreference()
                NSApp.deactivate()
            }

        case .permissionRequired:
            camera.requestAccess()

        case .requestingPermission, .starting:
            break
        }
    }

    func isMouseHovering(position: NSPoint = NSEvent.mouseLocation) -> Bool {
        let screenFrame = getScreenFrame(screenUUID)
        if let frame = screenFrame {
            let baseY = frame.maxY - notchSize.height
            let baseX = frame.midX - notchSize.width / 2

            return position.y >= baseY && position.x >= baseX && position.x <= baseX + notchSize.width
        }

        return false
    }

    /// Resizes the open notch when the tab (or the notes layout) changes; some tabs are taller.
    private func setupContentSizeObserver() {
        Publishers.CombineLatest3(
            coordinator.$currentView.removeDuplicates(),
            coordinator.$selectedExtensionTabID.removeDuplicates(),
            coordinator.$notesLayoutState.removeDuplicates()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            guard let self, self.notchState == .open else { return }
            self.updateOpenNotchSize()
        }
        .store(in: &cancellables)
    }

    private func updateOpenNotchSize() {
        let targetSize = notchOpenSize(for: coordinator.tabSelection)
        guard notchSize != targetSize else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            notchSize = targetSize
        }
    }

    func setScrollGestureSuppression(_ active: Bool, token: UUID) {
        if active {
            scrollGestureSuppressionTokens.insert(token)
        } else {
            scrollGestureSuppressionTokens.remove(token)
        }

        isScrollGestureActive = !scrollGestureSuppressionTokens.isEmpty
    }

    private func resetScrollGestureSuppression() {
        scrollGestureSuppressionTokens.removeAll()
        isScrollGestureActive = false
    }

    @discardableResult
    func open() -> Bool {
        guard !coordinator.firstLaunch, notchState != .open else { return false }
        // Never let the notch open while the screen is locked (privacy: no calendar/music/shelf
        // on the lock screen). Neutralizes every open() caller — hover, tap, gesture, drag, shortcut.
        guard !coordinator.screenLocked else { return false }

        isMusicAppClosed = Defaults[.hidePlayerWhenAppClosed] && !MusicManager.shared.isMusicAppRunning
        if isMusicAppClosed {
            observeMusicAppReturn()
        } else {
            musicAppObserver = nil
        }
        // Every opening route belongs to the pending/active workflow, regardless
        // of which part of the notch was entered or which tab closing selected.
        let workflow = DailyPlanningManager.shared
        if workflow.isAwaitingPresentation {
            if let screenUUID { coordinator.selectedScreenUUID = screenUUID }
            workflow.activatePendingSession(requestPresentation: false)
        }
        if workflow.isPresenting || workflow.isFinishingSession {
            coordinator.currentView = .dailyPlanning
        }

        self.notchSize = notchOpenSize(for: coordinator.tabSelection)
        self.notchState = .open
        TabShortcutController.setOpen(true, for: self)

        // Force music information update when notch is opened
        MusicManager.shared.forceUpdate()
        installClickOutsideMonitor()

        return true
    }

    func close() {
        // Do not close while a share picker or sharing service is active
        if SharingStateManager.shared.preventNotchClose {
            return
        }
        removeClickOutsideMonitor()
        // The camera is on-demand: the notch closing always ends capture.
        // Intent clears too, so no recovery path can reopen it while closed.
        camera.stopSession()
        self.notchSize = getClosedNotchSize(screenUUID: self.screenUUID)
        self.closedNotchSize = self.notchSize
        self.notchState = .closed
        TabShortcutController.setOpen(false, for: self)
        self.isPopoverActive = false
        resetScrollGestureSuppression()
        if self.coordinator.shouldShowSneakPeek(on: self.screenUUID) {
            self.coordinator.toggleSneakPeek(status: false, type: .music, targetScreenUUID: self.screenUUID)
        }
        self.edgeAutoOpenActive = false
        self.shelfOpenedByDrag = false

        // Set the current view to shelf if it contains files and the user enables openShelfByDefault
        // Otherwise, if the user has not enabled openLastShelfByDefault, set the view to home
        if Defaults[.boringShelf] && !ShelfStateViewModel.shared.isEmpty && Defaults[.openShelfByDefault] {
            coordinator.currentView = .shelf
        } else if !coordinator.openLastTabByDefault {
            coordinator.currentView = coordinator.resolveDefaultView()
        }

        // The branches above can land on a tab whose feature is disabled.
        coordinator.normalizeCurrentViewIfNeeded()
    }

    func closeHello() {
        Task { @MainActor in
            withAnimation(animationLibrary.animation) {
                coordinator.helloAnimationRunning = false
                close()
            }
        }
    }
}
