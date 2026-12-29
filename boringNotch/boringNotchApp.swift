// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  boringNotchApp.swift
//  boringNotchApp
//
//  Created by Harsh Vardhan  Goswami  on 02/08/24.
//

import AVFoundation
import AppKit
import Combine
import Defaults
import KeyboardShortcuts
import Sparkle
import SwiftUI

@MainActor
enum LegacyAppBundleMigration {
    static let legacyBundleName = BoringNotchAppBundleNames.legacy
    static let currentBundleName = BoringNotchAppBundleNames.current
    static var isRelaunching = false

    enum MigrationError: Swift.Error {
        case destinationExists(URL)
    }

    static func destinationURL(for bundleURL: URL) -> URL? {
        guard bundleURL.lastPathComponent == legacyBundleName else { return nil }
        return bundleURL.deletingLastPathComponent()
            .appendingPathComponent(currentBundleName, isDirectory: true)
    }

    @discardableResult
    static func migrateIfNeeded(
        at bundleURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL? {
        guard let destinationURL = destinationURL(for: bundleURL) else { return nil }
        guard !fileManager.fileExists(atPath: destinationURL.path) else {
            throw MigrationError.destinationExists(destinationURL)
        }

        try fileManager.moveItem(at: bundleURL, to: destinationURL)
        return destinationURL
    }
}

extension NSApplication {
    @discardableResult
    func applyDockIconPreference() -> Bool {
        setActivationPolicy(Defaults[.hideDockIcon] ? .accessory : .regular)
    }
}

@main
struct DynamicNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Default(.menubarIcon) var showMenuBarIcon
    @Environment(\.openWindow) var openWindow

    private let sparkleUpdaterDelegate: BoringSparkleUpdaterDelegate
    let updaterController: SPUStandardUpdaterController

    init() {
        #if DEBUG
        OTPDetector.runSelfCheck()
        #endif
        let sparkleUpdaterDelegate = BoringSparkleUpdaterDelegate()
        self.sparkleUpdaterDelegate = sparkleUpdaterDelegate
        updaterController = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: sparkleUpdaterDelegate, userDriverDelegate: nil)
        SoftwareUpdateStore.updater = updaterController.updater

        // Initialize the settings window controller with the updater controller
        SettingsWindowController.shared.setUpdaterController(updaterController)

        let updaterController = self.updaterController
        Task { @MainActor in
            let sourceURL = Bundle.main.bundleURL
            if let destinationURL = LegacyAppBundleMigration.destinationURL(for: sourceURL) {
                let migrated = await XPCHelperClient.shared.migrateLegacyAppBundle(
                    from: sourceURL,
                    to: destinationURL
                )
                if migrated {
                    ApplicationRelauncher.restart(at: destinationURL) {
                        LegacyAppBundleMigration.isRelaunching = true
                    }
                    return
                }
                NSLog("Failed to migrate legacy Boring Notch app bundle at %@", sourceURL.path)
            }
            updaterController.startUpdater()
        }
    }

    var body: some Scene {
        MenuBarExtra("boring.notch", systemImage: "sparkle", isInserted: $showMenuBarIcon) {
            Button("Settings") {
                DispatchQueue.main.async {
                    SettingsWindowController.shared.showWindow()
                }
            }
            .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
            CheckForUpdatesView(updater: updaterController.updater)
            Divider()
            if NotchAvoidanceController.isSupported {
                MenuBarAccessMenu()
                Divider()
            }
            Button("Restart Boring Notch") {
                ApplicationRelauncher.restart()
            }
            Button("Quit", role: .destructive) {
                NSApplication.shared.terminate(self)
            }
            .keyboardShortcut(KeyEquivalent("Q"), modifiers: .command)
        }
    }
}

@MainActor
enum SoftwareUpdateStore {
    static var updater: SPUUpdater?
}

@MainActor
final class BoringSparkleUpdaterDelegate: NSObject, SPUUpdaterDelegate {
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        false
    }

    @objc func feedURLString(for updater: SPUUpdater) -> String? {
        Defaults[.updateChannel].feedURLString
    }

    @objc func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        Defaults[.updateChannel].allowedSparkleChannels
    }
}

/// App-lifecycle glue: shortcuts, onboarding, termination, observer wiring.
/// All notch-window / per-screen view-model / drag-detector lifecycle lives
/// in `NotchWindowManager` (see managers/NotchWindowManager.swift).
final class AppDelegate: NSObject, NSApplicationDelegate {
    let camera = CameraModel()
    var statusItem: NSStatusItem?
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    var quickShareService = QuickShareService.shared
    var closeNotchTask: Task<Void, Never>?
    private lazy var windowManager = NotchWindowManager(camera: camera)
    var dailyWorkflowDismissTask: Task<Void, Never>?
    private var onboardingWindowController: NSWindowController?
    private var cancellables = Set<AnyCancellable>()
    private var screenLockedObserver: Any?
    private var screenUnlockedObserver: Any?
    private var workspaceObservers: [Any] = []
    private var notchRecoveryTask: Task<Void, Never>?
    private var observers: [Any] = []
    private var activeDisplayObserver: NSObjectProtocol?
    private var displayModeTask: Task<Void, Never>?
    private var observedDisplayMode: DisplayMode?

    /// Kept for existing internal readers; the state itself moved to the manager.
    var windows: [String: NSWindow] { windowManager.windows }
    var viewModels: [String: BoringViewModel] { windowManager.viewModels }
    var window: NSWindow? { windowManager.window }
    var vm: BoringViewModel { windowManager.primaryViewModel }
    private var didCompleteLaunch = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    @MainActor
    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        // Opening the app again is how users try to get a vanished notch back.
        if didCompleteLaunch { recoverNotch(force: true) }
        SettingsWindowController.shared.showWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if LegacyAppBundleMigration.isRelaunching { return }
        // The installer-location guard exits before app services start. Avoid lazily
        // initializing those services just to tear them down during that early exit.
        guard didCompleteLaunch else { return }

        // Flush debounced shelf persistence to avoid losing recent changes
        ShelfStateViewModel.shared.flushSync()

        NotificationCenter.default.removeObserver(self)
        if let observer = screenLockedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            screenLockedObserver = nil
        }
        if let observer = screenUnlockedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            screenUnlockedObserver = nil
        }
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        notchRecoveryTask?.cancel()
        MainActor.assumeIsolated {
            ExtensionManager.shared.stop()
            BuiltinLiveActivitySource.shared.stop()
            MusicManager.shared.destroy()
            NotchAvoidanceController.shared.stop()
            windowManager.cleanup()
            LockScreenWidgetCoordinator.shared.shutdown()
            FloatingDropTargetController.shared.stop()
            ScreenTimeManager.shared.stop()
        }
        CaffeineManager.shared.deactivate()
        BetterDisplayManager.shared.stopObserving()
        LunarManager.shared.stopListening()
        LunarManager.shared.configureLunarOSD(hide: false)
        XPCHelperClient.shared.shutdown()
        ScreenRecordingManager.shared.stopMonitoring()
        // Stop capturing before the final write, then flush the debounced snapshot — without
        // this the last captures before quit are lost.
        ClipboardMonitor.shared.stop()
        ClipboardPersistenceService.shared.flush()

        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()

        displayModeTask?.cancel()
        MainActor.assumeIsolated { setActiveDisplayObserver(enabled: false, reposition: false) }
    }

    @MainActor
    func onScreenLocked() {
        ExtensionManager.shared.setScreenLocked(true)
        // Don't record anything while the login window is up.
        ClipboardMonitor.shared.stop()
        windowManager.screenLocked()
        LockScreenWidgetCoordinator.shared.screenDidLock()
    }

    @MainActor
    func onScreenUnlocked() {
        ExtensionManager.shared.setScreenLocked(false)
        ClipboardMonitor.shared.startIfEnabled()
        windowManager.screenUnlocked()
        LockScreenWidgetCoordinator.shared.screenDidUnlock()
        // The displays may still be settling when the unlock lands right after a wake.
        scheduleNotchRecovery()
    }

    /// Re-checks the notch once right after an event that can leave it torn down (wake, unlock,
    /// display change, user switch) and again once the displays have settled.
    @MainActor
    private func scheduleNotchRecovery() {
        notchRecoveryTask?.cancel()
        notchRecoveryTask = Task { @MainActor [weak self] in
            // Displays keep re-enumerating for a few seconds after a wake: check at 1 s and 4 s.
            for delay in [Duration.seconds(1), .seconds(3)] {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                self.recoverNotch()
            }
        }
    }

    @MainActor
    private func recoverNotch(force: Bool = false) {
        // Lock and unlock arrive as distributed notifications, which a long sleep or a user
        // switch can drop or reorder. A lost unlock kept the notch torn down (lock-screen notch
        // off) or parked, non-interactive, in the lock-screen space until the next unlock.
        if windowManager.isScreenLocked, Self.sessionIsUnlockedOnConsole {
            // Rebuilds the windows and schedules its own recheck.
            onScreenUnlocked()
            return
        }
        windowManager.ensureNotchWindowsVisible(force: force)
    }

    /// Whether this user's session is frontmost and unlocked, read from the window server
    /// rather than inferred from the last lock/unlock notification.
    private static var sessionIsUnlockedOnConsole: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session[kCGSessionOnConsoleKey] as? Bool == true
            && session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard installationLocationAllowsLaunch() else { return }
        didCompleteLaunch = true
        // Adapters of a killed earlier run that predates the stdin watcher.
        Task { await XPCHelperClient.shared.terminateOrphanedNowPlayingAdapters() }
        // Starts listening for accessory connections when enabled in Settings.
        _ = BluetoothAccessoryManager.shared
        SettingsWindowController.shared.setCamera(camera)
        // Built-in activities feed the shared renderer; ExtensionManager only
        // loads extensions the user installed and enabled (no network).
        BuiltinLiveActivitySource.shared.start()
        ExtensionManager.shared.start()
        migrateDisplayModeIfNeeded()
        NSApp.applyDockIconPreference()

        if Defaults[.enableScreenRecordingDetection] {
            ScreenRecordingManager.shared.startMonitoring()
        }

        Defaults.publisher(.enableScreenRecordingDetection, options: []).sink { _ in
            if Defaults[.enableScreenRecordingDetection] {
                ScreenRecordingManager.shared.startMonitoring()
            } else {
                ScreenRecordingManager.shared.stopMonitoring()
            }
        }.store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenConfigurationDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        observers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.selectedScreenChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.windowManager.adjustWindowPosition(changeAlpha: true)
                self?.windowManager.setupDragDetectors()
                LockScreenWidgetCoordinator.shared.refresh()
            }
        })

        // The narrowest allowed open notch depends on these, so the window may
        // need to grow when one is turned on.
        observers.append(Defaults.publisher(keys: .showCalendar, .showMirror, options: [])
            .sink { _ in
                NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
            })

        observers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.notchHeightChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.windowManager.adjustWindowPosition()
                self?.windowManager.setupDragDetectors()
            }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.expandedDragDetectionChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.windowManager.setupDragDetectors()
            }
        })

        // Use closure-based observers for DistributedNotificationCenter and keep tokens for removal
        screenLockedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(rawValue: "com.apple.screenIsLocked"),
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.onScreenLocked()
                }
        }

        screenUnlockedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(rawValue: "com.apple.screenIsUnlocked"),
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.onScreenUnlocked()
                }
        }

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        // Safety net for a wake without an unlock event (no password required): the notch
        // must not stay delegated to the SkyLight space above other apps.
        workspaceObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.windowManager.screenWoke()
                    self?.scheduleNotchRecovery()
                }
        })
        // The displays waking (also without a system sleep) or this session coming back from
        // a user switch can find the notch windows torn down.
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceObservers.append(workspaceCenter.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        self?.scheduleNotchRecovery()
                    }
            })
        }
        // Unlocking hands activation back from loginwindow to an app: the next event that can
        // notice an unlock whose notification was lost.
        workspaceObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.windowManager.isScreenLocked else { return }
                    self.scheduleNotchRecovery()
                }
        })

        NotchAvoidanceController.shared.start()

        KeyboardShortcuts.onKeyDown(for: .toggleSneakPeek) { [weak self] in
            guard let self = self else { return }
            if Defaults[.sneakPeekStyles] == .inline {
                let newStatus = !self.coordinator.expandingView.show
                self.coordinator.toggleExpandingView(status: newStatus, type: .music)
            } else {
                self.coordinator.toggleSneakPeek(
                    status: !self.coordinator.isAnySneakPeekShowing,
                    type: .music,
                    duration: 3.0
                )
            }
        }

        // Registered once at launch: KeyboardShortcuts appends handlers, so registering
        // inside the key-down handler would stack a new toggle on every keypress.
        KeyboardShortcuts.onKeyUp(for: .toggleSneakPeek) { [weak self] in
            guard let self = self, Defaults[.sneakPeekStyles] == .inline else { return }
            self.coordinator.toggleSneakPeek(
                status: !self.coordinator.isAnySneakPeekShowing,
                type: .music
            )
        }

        // Tab shortcuts aren't customizable, so drop any binding recorded by an older build
        KeyboardShortcuts.reset(KeyboardShortcuts.Name.tabShortcuts)

        // Disabled until a notch opens — see TabShortcutController
        TabShortcutController.updateRegistration()

        for (index, name) in KeyboardShortcuts.Name.selectTabShortcuts.enumerated() {
            KeyboardShortcuts.onKeyDown(for: name) { [weak self] in
                self?.selectTab(at: index)
            }
        }

        KeyboardShortcuts.onKeyDown(for: .nextTab) { [weak self] in
            self?.cycleTab(by: 1)
        }

        KeyboardShortcuts.onKeyDown(for: .previousTab) { [weak self] in
            self?.cycleTab(by: -1)
        }

        KeyboardShortcuts.onKeyDown(for: .toggleMicrophone) {
            MicrophoneManager.shared.toggleMute()
        }

        KeyboardShortcuts.onKeyDown(for: .togglePomodoro) {
            Task { @MainActor in
                guard Defaults[.enablePomodoro] else { return }
                PomodoroManager.shared.toggle()
            }
        }

        KeyboardShortcuts.onKeyDown(for: .openTodos) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, Defaults[.showTodosTab] else { return }

                let mouseLocation = NSEvent.mouseLocation
                var viewModel = self.vm
                if Defaults[.displayMode] == .allDisplays,
                   let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }),
                   let uuid = screen.displayUUID,
                   let screenViewModel = self.viewModels[uuid] {
                    viewModel = screenViewModel
                }

                _ = viewModel.open()
                self.coordinator.currentView = .todos
            }
        }

        KeyboardShortcuts.onKeyDown(for: .toggleNotchOpen) { [weak self] in
            Task { [weak self] in
                guard let self = self else { return }

                let mouseLocation = NSEvent.mouseLocation

                var viewModel = self.vm

                if Defaults[.displayMode] == .allDisplays {
                    for screen in NSScreen.screens {
                        if screen.frame.contains(mouseLocation) {
                            if let uuid = screen.displayUUID, let screenViewModel = self.viewModels[uuid] {
                                viewModel = screenViewModel
                                break
                            }
                        }
                    }
                }

                self.closeNotchTask?.cancel()
                self.closeNotchTask = nil

                switch viewModel.notchState {
                case .closed:
                    var didOpen = false
                    await MainActor.run {
                        didOpen = viewModel.open()
                    }
                    guard didOpen else { return }

                    let task = Task { [weak viewModel] in
                        do {
                            try await Task.sleep(for: .seconds(3))
                            await MainActor.run {
                                viewModel?.close()
                            }
                        } catch { }
                    }
                    self.closeNotchTask = task
                case .open:
                    await MainActor.run {
                        viewModel.close()
                    }
                }
            }
        }

        // Opens the notch straight to clipboard history (or closes it if already showing).
        KeyboardShortcuts.onKeyDown(for: .openClipboardHistory) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, Defaults[.clipboardHistoryEnabled] else { return }

                let mouseLocation = NSEvent.mouseLocation
                var viewModel = self.vm
                if Defaults[.displayMode] == .allDisplays,
                   let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }),
                   let uuid = screen.displayUUID,
                   let screenViewModel = self.viewModels[uuid] {
                    viewModel = screenViewModel
                }
                self.closeNotchTask?.cancel()
                self.closeNotchTask = nil

                if viewModel.notchState == .open && self.coordinator.currentView == .clipboard {
                    viewModel.close()
                } else {
                    _ = viewModel.open()
                    self.coordinator.currentView = .clipboard
                }
            }
        }

        // Sync notch height with real value on app launch if mode is matchRealNotchSize
        syncNotchHeightIfNeeded()

        windowManager.prepareInitialWindows()
        FloatingDropTargetController.shared.start { [weak windowManager] in
            windowManager?.isAnyNotchOpen ?? false
        }

        displayModeTask = Task { @MainActor [weak self] in
            for await mode in Defaults.updates(.displayMode, initial: true) {
                guard let self else { return }

                let previousMode = self.observedDisplayMode
                self.observedDisplayMode = mode

                if let previousMode, (previousMode == .allDisplays) != (mode == .allDisplays) {
                    self.windowManager.cleanupWindows(shouldInvert: true)
                }

                self.setActiveDisplayObserver(enabled: mode == .activeDisplay, reposition: false)
                self.windowManager.adjustWindowPosition(changeAlpha: true)
                self.windowManager.setupDragDetectors()
            }
        }

        ClipboardMonitor.shared.startIfEnabled()
        // Reclaim blob files orphaned by a crash between trimming the history and deleting them.
        ClipboardStore.shared.collectGarbage()

        Task { @MainActor [weak self] in
            let manager = DailyPlanningManager.shared
            manager.onNeedsPresentation = { [weak self] in
                self?.presentDailyWorkflow()
            }
            manager.onDidFinish = { [weak self] in
                self?.dismissDailyWorkflow()
            }
            manager.onOpenSettings = { [weak self] in
                self?.vm.close()
                self?.viewModels.values.forEach { $0.close() }
                SettingsWindowController.shared.showWindow(tab: .dailyPlanning)
            }
            manager.start()
        }

        ScreenTimeManager.shared.start()

        if coordinator.firstLaunch {
            DispatchQueue.main.async {
                self.showOnboardingWindow()
            }
            playWelcomeSound()
        }

        // make sure OSD subsystems are in the right state now that initial
        // notch windows have been created/cleaned up
        coordinator.applyOSDSources()

        DispatchQueue.main.async {
            if ApplicationRelauncher.consumeReopenSettingsRequest() {
                SettingsWindowController.shared.showWindow()
            }
        }
    }

    /// Selects the tab at `index`, falling back to the last tab when `index` is past the end.
    private func selectTab(at index: Int) {
        let tabs = coordinator.availableTabs
        guard coordinator.tabsVisible, !tabs.isEmpty else { return }
        coordinator.selectTab(tabs[min(index, tabs.count - 1)])
    }

    /// Steps through `tabs` by `offset`, wrapping around at either end.
    private func cycleTab(by offset: Int) {
        let tabs = coordinator.availableTabs
        guard coordinator.tabsVisible,
              let current = tabs.firstIndex(of: coordinator.tabSelection)
        else { return }
        let next = (current + offset + tabs.count) % tabs.count
        selectTab(at: next)
    }

    private func migrateDisplayModeIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "displayMode") == nil else { return }

        let mode: DisplayMode
        if Defaults[.showOnAllDisplays] {
            mode = .allDisplays
        } else if Defaults[.followActiveDisplay] {
            mode = .activeDisplay
        } else if Defaults[.automaticallySwitchDisplay] {
            mode = .fallbackIfPreferredUnavailable
        } else {
            mode = .preferredDisplay
        }

        Defaults[.displayMode] = mode
    }

    private static let activeDisplayDidChangeNotification =
        Notification.Name("NSWorkspaceActiveDisplayDidChangeNotification")

    @MainActor
    private func setActiveDisplayObserver(enabled: Bool, reposition: Bool = true) {
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        if enabled {
            guard activeDisplayObserver == nil else { return }

            activeDisplayObserver = workspaceCenter.addObserver(
                forName: Self.activeDisplayDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.windowManager.adjustWindowPosition(changeAlpha: true)
                    self.windowManager.setupDragDetectors()
                }
            }
        } else if let observer = activeDisplayObserver {
            workspaceCenter.removeObserver(observer)
            activeDisplayObserver = nil
        }

        guard reposition else { return }

        windowManager.adjustWindowPosition(changeAlpha: true)
        windowManager.setupDragDetectors()
    }

    private func installationLocationAllowsLaunch() -> Bool {
        guard isRunningFromInstaller else { return true }

        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "Move Boring Notch to Applications"
        alert.informativeText = "Boring Notch is still running from the installer. To keep it available after you eject the disk image or restart your Mac, drag Boring Notch into Applications, then open the copy in Applications."
        alert.addButton(withTitle: "Open Applications & Quit")
        alert.addButton(withTitle: "Quit")

        if alert.runModal() == .alertFirstButtonReturn {
            let applicationsURL = FileManager.default.urls(
                for: .applicationDirectory,
                in: .localDomainMask
            ).first ?? URL(fileURLWithPath: "/Applications", isDirectory: true)

            NSWorkspace.shared.open(applicationsURL)

            let bundleURL = Bundle.main.bundleURL.standardizedFileURL
            if bundleURL.path.hasPrefix("/Volumes/") {
                NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
            }
        }

        NSApp.terminate(nil)
        return false
    }

    private var isRunningFromInstaller: Bool {
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL

        if bundleURL.pathComponents.contains("AppTranslocation") {
            return true
        }

        let values = try? bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return values?.volumeIsReadOnly == true
    }

    @MainActor
    private func presentDailyWorkflow() {
        guard DailyPlanningManager.shared.isPresenting else { return }

        closeNotchTask?.cancel()
        closeNotchTask = nil
        dailyWorkflowDismissTask?.cancel()
        dailyWorkflowDismissTask = nil
        coordinator.currentView = .dailyPlanning

        if Defaults[.displayMode] == .allDisplays {
            let preferredViewModel = viewModels[coordinator.selectedScreenUUID] ?? viewModels.values.first
            _ = preferredViewModel?.open()
        } else {
            _ = vm.open()
        }
    }

    @MainActor
    private func dismissDailyWorkflow() {
        vm.close()
        viewModels.values.forEach { $0.close() }

        dailyWorkflowDismissTask?.cancel()
        dailyWorkflowDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled, let self else { return }

            // The daily view stays empty until every notch window has finished closing.
            self.coordinator.currentView = Defaults[.defaultNotchView]
            DailyPlanningManager.shared.completeFinishingSession()
            self.dailyWorkflowDismissTask = nil
        }
    }

    func playWelcomeSound() {
        let audioPlayer = AudioPlayer()
        audioPlayer.play(fileName: "boring", fileExtension: "m4a")
    }

    @objc func screenConfigurationDidChange() {
        windowManager.screenConfigurationDidChange()
        LockScreenWidgetCoordinator.shared.refresh()
        // The change may be one step of a display list that is still settling.
        scheduleNotchRecovery()

        if DailyPlanningManager.shared.isPresenting {
            Task { @MainActor in
                self.presentDailyWorkflow()
            }
        }
    }

    @objc func togglePopover(_ sender: Any?) {
        if window?.isVisible == true {
            window?.orderOut(nil)
        } else {
            window?.orderFrontRegardless()
        }
    }

    @objc func showMenu() {
        statusItem?.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc func quitAction() {
        NSApplication.shared.terminate(self)
    }

    private func showOnboardingWindow(step: OnboardingStep = .welcome) {
        if onboardingWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.center()
            window.title = String(localized: "Onboarding")
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.level = .floating
            window.contentView = NSHostingView(
                rootView: OnboardingView(
                    step: step,
                    updater: SoftwareUpdateStore.updater,
                    onFinish: {
                        window.orderOut(nil)
//                        NSApp.setActivationPolicy(.accessory)
                        window.close()
                        NSApp.deactivate()
                    },
                    onOpenSettings: {
                        window.close()
                        SettingsWindowController.shared.showWindow()
                    }
                ))
            window.isRestorable = false
            window.identifier = NSUserInterfaceItemIdentifier("OnboardingWindow")

            onboardingWindowController = NSWindowController(window: window)
        }

//        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindowController?.window?.level = .floating
        onboardingWindowController?.window?.makeKeyAndOrderFront(nil)
        onboardingWindowController?.window?.orderFrontRegardless()
    }
}
