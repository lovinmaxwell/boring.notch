// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  BoringViewCoordinator.swift
//  boringNotch
//
//  Created by Alexander on 2024-11-20.
//

import AppKit
import Combine
import Defaults
import SwiftUI

enum SneakContentType {
    case brightness
    case volume
    case backlight
    case music
    case mic
    case battery
    case network
    case download
    case recording // Added recording type 
    case pomodoro
    case bluetooth
}

struct SneakPeekState {
    var show: Bool = false
    var type: SneakContentType = .music
    var value: CGFloat = 0
    var icon: String = ""
    var accent: Color?
    var targetScreenUUID: String?
}

enum BrowserType {
    case chromium
    case safari
}

struct ExpandedItem {
    var show: Bool = false
    var type: SneakContentType = .battery
    var value: CGFloat = 0
    var browser: BrowserType = .chromium
}

@MainActor
final class BoringViewCoordinator: ObservableObject {
    static let shared = BoringViewCoordinator()

    @Published var calendarDate = Date()
    /// The built-in tab. Any route that picks a built-in tab (tab bar,
    /// shortcuts, drag-to-shelf) also leaves an open extension tab.
    @Published var currentView: NotchViews = Defaults[.defaultNotchView] {
        didSet { if selectedExtensionTabID != nil { selectedExtensionTabID = nil } }
    }
    /// An installed extension's tab shown instead of `currentView`, if any.
    /// Kept apart from `NotchViews`, which is persisted by raw value.
    @Published private(set) var selectedExtensionTabID: ExtensionTabID?
    @Published var notesLayoutState: NotesLayoutState = .list
    @Published var helloAnimationRunning: Bool = false
    /// Drives the one-shot lock → open morph shown in the notch on unlock.
    /// Self-healing: a backup timeout clears it even if the view is torn down
    /// (display change / window recreation) before `onFinish` fires.
    @Published var unlockAnimationRunning: Bool = false {
        didSet {
            guard unlockAnimationRunning, !oldValue else {
                if !unlockAnimationRunning { unlockAnimationTask?.cancel() }
                return
            }
            unlockAnimationTask?.cancel()
            unlockAnimationTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled else { return }
                self.unlockAnimationRunning = false
            }
        }
    }
    private var unlockAnimationTask: Task<Void, Never>?
    /// True for the ENTIRE duration the Mac is locked while we keep the notch on the lock
    /// screen. No timeout — a Mac can stay locked for hours. Gates ALL notch content and
    /// interactivity so nothing private is shown or reachable over the lock screen.
    /// Set on lock, cleared on unlock / wake.
    @Published var screenLocked: Bool = false
    /// +1 when moving to a tab further right, -1 further left; drives the slide direction.
    @Published private(set) var tabDirection: CGFloat = 1
    private var osdEnableTask: Task<Void, Never>?

    /// Tabs slide in the direction of travel only while tab swipes are on; otherwise
    /// tab changes keep the plain cross-fade.
    var tabSlideEnabled: Bool {
        Defaults[.enableGestures] && Defaults[.enableTabSwipeGesture]
    }

    /// Animated tab change for the tab bar, the tab shortcuts and swipes.
    /// Built-in tabs slide (tabSlideEnabled); extension tabs and leaving one switch with a fade.
    func selectTab(_ selection: NotchTabSelection, animation: Animation? = .smooth) {
        if case .builtIn(let view) = selection, selectedExtensionTabID == nil {
            selectTab(view)
        } else {
            withAnimation(animation) { tabSelection = selection }
        }
    }

    func selectTab(_ view: NotchViews) {
        guard view != currentView else { return }
        let order = NotchViews.enabledViews
        guard tabSlideEnabled,
              let from = order.firstIndex(of: currentView),
              let to = order.firstIndex(of: view) else {
            withAnimation(.smooth) { currentView = view }
            return
        }
        // Set the direction first and switch on the next run loop, so the outgoing
        // view has already picked up the new direction for its removal transition.
        tabDirection = to > from ? 1 : -1
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                self.currentView = view
            }
        }
    }

    /// Moves one tab left (-1) or right (+1); does nothing at either end.
    func selectAdjacentTab(_ step: Int) {
        let order = NotchViews.enabledViews
        guard tabsVisible, let index = order.firstIndex(of: currentView) else { return }
        let target = index + step
        guard order.indices.contains(target) else { return }
        selectTab(order[target])
    }

    @AppStorage("firstLaunch") var firstLaunch: Bool = true
    @AppStorage("musicLiveActivityEnabled") var musicLiveActivityEnabled: Bool = true
    @AppStorage("currentMicStatus") var currentMicStatus: Bool = true

    @AppStorage("alwaysShowTabs") var alwaysShowTabs: Bool = true {
        didSet {
            if !alwaysShowTabs {
                openLastTabByDefault = false
                if ShelfStateViewModel.shared.isEmpty || !Defaults[.openShelfByDefault] {
                    currentView = resolveDefaultView()
                }
                normalizeCurrentViewIfNeeded()
            }
        }
    }

    @AppStorage("openLastTabByDefault") var openLastTabByDefault: Bool = false {
        didSet {
            if openLastTabByDefault {
                alwaysShowTabs = true
            }
        }
    }

    // Legacy storage for migration
    @AppStorage("preferred_screen_name") private var legacyPreferredScreenName: String?

    // New UUID-based storage
    @AppStorage("preferred_screen_uuid") var preferredScreenUUID: String? {
        didSet {
            if let uuid = preferredScreenUUID {
                selectedScreenUUID = uuid
            }
            NotificationCenter.default.post(name: Notification.Name.selectedScreenChanged, object: nil)
        }
    }

    @Published var selectedScreenUUID: String = NSScreen.main?.displayUUID ?? ""

    @Published var optionKeyPressed: Bool = true
    private var accessibilityObserver: Any?
    private var osdReplacementCancellable: AnyCancellable?
    private var boringShelfCancellable: AnyCancellable?
    private var showCalendarCancellable: AnyCancellable?
    private var tabAvailabilityCancellables = Set<AnyCancellable>()
    private var systemStatsCancellable: AnyCancellable?
    private var osdSourceCancellables: [AnyCancellable] = []
    private var notificationLiveActivityCancellable: AnyCancellable?
    private var uiEventCancellable: AnyCancellable?
    private var extensionTabsCancellable: AnyCancellable?
    private var compactModeCancellable: AnyCancellable?

    private init() {
        // Perform migration from name-based to UUID-based storage
        if preferredScreenUUID == nil, let legacyName = legacyPreferredScreenName {
            // Try to find screen by name and migrate to UUID
            if let screen = NSScreen.screens.first(where: { $0.localizedName == legacyName }),
               let uuid = screen.displayUUID {
                preferredScreenUUID = uuid
                NSLog("✅ Migrated display preference from name '\(legacyName)' to UUID '\(uuid)'")
            } else {
                // Fallback to main screen if legacy screen not found
                preferredScreenUUID = NSScreen.main?.displayUUID
                NSLog("⚠️ Could not find display named '\(legacyName)', falling back to main screen")
            }
            // Clear legacy value after migration
            legacyPreferredScreenName = nil
        } else if preferredScreenUUID == nil {
            // No legacy value, use main screen
            preferredScreenUUID = NSScreen.main?.displayUUID
        }

        selectedScreenUUID = preferredScreenUUID ?? NSScreen.main?.displayUUID ?? ""
        extensionTabsCancellable = ExtensionTabRegistry.shared.$tabs.sink { [weak self] tabs in
            // @Published sends before assigning its backing array.
            self?.reconcileExtensionTab(availableTabs: tabs)
        }
        compactModeCancellable = Defaults.publisher(.compactMode).sink { [weak self] change in
            Task { @MainActor in
                self?.reconcileExtensionTab(presentation: change.newValue ? .compact : .regular)
            }
        }
        // Observe changes to accessibility authorization and react accordingly
        accessibilityObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.accessibilityAuthorizationChanged,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                let authorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
                if authorized {
                    if Defaults[.osdReplacement] {
                        await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
                    }
                    if Defaults[.notificationLiveActivity] {
                        await SystemNotificationManager.shared.start()
                    }
                } else {
                    MediaKeyInterceptor.shared.stop()
                    SystemNotificationManager.shared.stop()
                }
            }
        }

        XPCHelperClient.shared.startMonitoringAccessibilityAuthorization()

        // Managers publish presentation events through the bus instead of
        // calling into the coordinator directly; the coordinator is the
        // single presenter (and keeps all show/hide policy in one place).
        uiEventCancellable = NotchUIEventBus.events
            .sink { [weak self] event in
                Task { @MainActor in
                    guard let self else { return }
                    switch event {
                    case .sneakPeek(
                        let type, let value, let icon, let accent, let uuid, let duration,
                        let provider
                    ):
                        guard Self.shouldPresentSneakPeek(
                            type: type, provider: provider,
                            mode: .current,
                            volumeSource: Defaults[.osdVolumeSource],
                            brightnessSource: Defaults[.osdBrightnessSource])
                        else { return }
                        self.toggleSneakPeek(
                            status: true, type: type, duration: duration, value: value,
                            icon: icon, accent: accent, targetScreenUUID: uuid)
                    case .expandingView(let type):
                        self.toggleExpandingView(status: true, type: type)
                    }
                }
            }

        // Observe changes to osdReplacement
        osdReplacementCancellable = Defaults.publisher(.osdReplacement)
            .sink { [weak self] change in
                Task { @MainActor in
                    guard let self = self else { return }

                    self.osdEnableTask?.cancel()
                    self.osdEnableTask = nil

                    if change.newValue {
                        self.osdEnableTask = Task { @MainActor in
                            await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
                        }
                    } else {
                        MediaKeyInterceptor.shared.stop()
                    }

                    self.applyOSDSources()
                }
            }
        // Observe changes to any of the OSD source selections
        osdSourceCancellables = [
            Defaults.publisher(.osdBrightnessSource).sink { [weak self] _ in Task { @MainActor in self?.applyOSDSources() } },
            Defaults.publisher(.osdVolumeSource).sink { [weak self] _ in Task { @MainActor in self?.applyOSDSources() } },
            Defaults.publisher(.osdKeepBoth).sink { [weak self] _ in Task { @MainActor in self?.applyOSDSources() } }
        ]
        boringShelfCancellable = Defaults.publisher(.boringShelf)
            .sink { [weak self] change in
                Task { @MainActor in
                    guard let self = self else { return }
                    if !change.newValue && self.currentView == .shelf {
                        self.replaceBuiltInView(self.resolveDefaultView())
                    }
                }
            }
        systemStatsCancellable = Defaults.publisher(.systemStatsEnabled)
            .sink { [weak self] change in
                Task { @MainActor in
                    guard let self = self else { return }
                    if !change.newValue && self.currentView == .stats {
                        self.replaceBuiltInView(self.resolveDefaultView())
                    }
                }
            }

        // Same guard for the calendar tab: disabling it while it's open must
        // not leave the notch on a tab that no longer renders.
        showCalendarCancellable = Defaults.publisher(.showCalendar)
            .sink { [weak self] change in
                Task { @MainActor in
                    guard let self = self else { return }
                    if !change.newValue && self.currentView == .calendar {
                        self.replaceBuiltInView(self.resolveDefaultView())
                    }
                }
            }

        // Clipboard history and the Pomodoro timer: drop off their tab the moment the
        // feature is switched off.
        for key in [Defaults.Keys.clipboardHistoryEnabled, .enablePomodoro, .showWeather, .showTodosTab, .enableNotes, .screenTimeEnabled, .captureEnabled, .showBatteryPage, .showBibleVerse, .showCameraTab, .notificationHistoryEnabled, .notificationLiveActivity, .showDock, .showDisplayTab, .showTimeTab, .showDateTab] {
            Defaults.publisher(key)
                .sink { [weak self] _ in
                    Task { @MainActor in self?.normalizeCurrentViewIfNeeded() }
                }
                .store(in: &tabAvailabilityCancellables)
        }

        // Observe changes to the notification live activity toggle; it owns
        // the notification watcher lifecycle.
        notificationLiveActivityCancellable = Defaults.publisher(.notificationLiveActivity)
            .sink { change in
                Task { @MainActor in
                    if change.newValue {
                        await SystemNotificationManager.shared.start()
                    } else {
                        SystemNotificationManager.shared.stop()
                    }
                }
            }

        Task { @MainActor in
            helloAnimationRunning = firstLaunch

            if Defaults[.osdReplacement] {
                await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
            }

            if Defaults[.notificationLiveActivity] {
                await SystemNotificationManager.shared.start()
            }
            self.applyOSDSources()
        }
    }

    // MARK: - Per-Screen Sneak Peek Management

    /// Keep both mirrors only the levels macOS itself changed; every other
    /// system event needs the replacement mode.
    static func modeAllowsSneakPeek(type: SneakContentType, mode: OSDPresentationMode) -> Bool {
        switch mode {
        case .replaceSystem: true
        case .keepBoth: [.music, .volume, .brightness, .backlight].contains(type)
        case .off: type == .music
        }
    }

    static func shouldPresentSneakPeek(
        type: SneakContentType, provider: OSDControlSource?, mode: OSDPresentationMode,
        volumeSource: OSDControlSource, brightnessSource: OSDControlSource
    ) -> Bool {
        guard modeAllowsSneakPeek(type: type, mode: mode) else { return false }
        guard let provider else { return true }
        // Sources only apply to the replacement; Keep both follows the system.
        if mode == .keepBoth { return provider == .builtin }
        switch type {
        case .volume: return volumeSource == provider
        case .brightness: return brightnessSource == provider
        default: return true
        }
    }

    // Dictionary to hold sneak peek state for each screen UUID
    @Published var sneakPeekStates: [String: SneakPeekState] = [:]

    // Dictionary to hold hide tasks for each screen UUID
    private var sneakPeekTasks: [String: Task<Void, Never>] = [:]

    func toggleSneakPeek(
        status: Bool, type: SneakContentType, duration: TimeInterval = 1.5, value: CGFloat = 0,
        icon: String = "", accent: Color? = nil, targetScreenUUID: String? = nil
    ) {
        guard Self.modeAllowsSneakPeek(type: type, mode: .current) else { return }

        Task { @MainActor in
            // Helper to update state for a specific UUID
            @MainActor
            func updateState(for uuid: String) {
                // If we don't have a state for this screen yet, initialize it
                var state = self.sneakPeekStates[uuid] ?? SneakPeekState(targetScreenUUID: uuid)

                withAnimation(.smooth) {
                    state.show = status
                    state.type = type
                    state.value = value
                    state.icon = icon
                    state.accent = accent
                    state.targetScreenUUID = uuid // Ensure UUID is set
                    self.sneakPeekStates[uuid] = state
                }

                if status {
                    self.scheduleSneakPeekHide(for: uuid, duration: duration)
                } else {
                    self.sneakPeekTasks[uuid]?.cancel()
                    self.sneakPeekTasks[uuid] = nil
                }
            }

            if let targetUUID = targetScreenUUID {
                // Update specific screen
                updateState(for: targetUUID)
            } else {
                // Update ALL connected screens + the main screen as fallback
                // We use known screen UUIDs from NSScreen
                let screens = NSScreen.screens.compactMap { $0.displayUUID }
                if screens.isEmpty {
                    // Fallback if no screens detected (unlikely in UI app but safe)
                     if let mainUUID = NSScreen.main?.displayUUID {
                         updateState(for: mainUUID)
                     }
                } else {
                    for uuid in screens {
                        updateState(for: uuid)
                    }
                }
            }
        }

        if type == .mic {
            currentMicStatus = value == 1
        }
    }

     func applyOSDSources() {
        // Capability discovery performs a same-value brightness write. Refresh
        // only through the enabled built-in lifecycle; disabling invalidates it.
        BrightnessManager.shared.invalidateTopology()
        let mode: OSDPresentationMode =
            NotchSpaceManager.shared.notchSpace.windows.isEmpty ? .off : .current

        // Keep both has no key events to react to: brightness and keyboard
        // backlight are watched only while that mode is on (volume has
        // CoreAudio listeners).
        if mode == .keepBoth {
            BrightnessManager.shared.startPassiveMonitoring()
            KeyboardBacklightManager.shared.startPassiveMonitoring()
        } else {
            BrightnessManager.shared.stopPassiveMonitoring()
            KeyboardBacklightManager.shared.stopPassiveMonitoring()
        }

        guard mode == .replaceSystem else {
            BetterDisplayManager.shared.stopObserving()
            LunarManager.shared.stopListening()
            LunarManager.shared.configureLunarOSD(hide: false)
            MediaKeyInterceptor.shared.stop()
            return
        }

        let brightness = Defaults[.osdBrightnessSource]
        let volume = Defaults[.osdVolumeSource]

        Task { @MainActor in
            await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
        }
        // BetterDisplay is used when either brightness or volume is set to it
        if brightness == .betterDisplay || volume == .betterDisplay {
            BetterDisplayManager.shared.startObserving()
        } else {
            BetterDisplayManager.shared.stopObserving()
        }

        // Lunar only supports brightness; disable Lunar's OSD when we replace it, restore when we don't
        if brightness == .lunar {
            LunarManager.shared.configureLunarOSD(hide: true)
            LunarManager.shared.startListening()
        } else {
            LunarManager.shared.stopListening()
            LunarManager.shared.configureLunarOSD(hide: false)
        }
    }

    func shouldShowSneakPeek(on screenUUID: String?) -> Bool {
        guard let uuid = screenUUID else { return false }
        return sneakPeekStates[uuid]?.show == true
    }

    var isAnySneakPeekShowing: Bool {
        return sneakPeekStates.values.contains { $0.show }
    }

    /// Whether the Home/Shelf tab bar is shown in the open notch header.
    var tabsVisible: Bool {
        !ExtensionTabRegistry.shared.tabs(for: extensionTabPresentation).isEmpty
            || (Defaults[.boringShelf] && (!ShelfStateViewModel.shared.isEmpty || alwaysShowTabs))
            || NotchViews.enabledViews.contains { ![.music, .calendar, .shelf].contains($0) }
    }

    // Helper to get state safely for binding/reading
    func sneakPeekState(for screenUUID: String?) -> SneakPeekState {
        guard let uuid = screenUUID else { return SneakPeekState() }
        return sneakPeekStates[uuid] ?? SneakPeekState(targetScreenUUID: uuid)
    }

    // Helper to get binding for SwiftUI views
    func binding(for screenUUID: String?) -> Binding<SneakPeekState> {
        Binding(
            get: { [weak self] in
                guard let self = self, let uuid = screenUUID else { return SneakPeekState() }
                return self.sneakPeekStates[uuid] ?? SneakPeekState(targetScreenUUID: uuid)
            },
            set: { [weak self] newValue in
                guard let self = self, let uuid = screenUUID else { return }
                self.sneakPeekStates[uuid] = newValue
            }
        )
    }

    private func scheduleSneakPeekHide(for screenUUID: String, duration: TimeInterval) {
        sneakPeekTasks[screenUUID]?.cancel()

        sneakPeekTasks[screenUUID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self = self, !Task.isCancelled else { return }

            await MainActor.run {
                withAnimation {
                    // We only want to hide it, not reset everything instantly which might cause glitches
                    if var state = self.sneakPeekStates[screenUUID] {
                         state.show = false
                         // Optional: reset type to something default if needed, but keeping last state is often fine until next show
                         // keeping original logic:
                         state.type = .music
                         self.sneakPeekStates[screenUUID] = state
                    }
                }
            }
        }
    }

    func toggleExpandingView(
        status: Bool,
        type: SneakContentType,
        value: CGFloat = 0,
        browser: BrowserType = .chromium
    ) {
        Task { @MainActor in
            withAnimation(.smooth) {
                // Single assignment: field-by-field would fire didSet (and objectWillChange) four times
                self.expandingView = ExpandedItem(show: status, type: type, value: value, browser: browser)
            }
        }
    }

    private var expandingViewTask: Task<Void, Never>?

    @Published var expandingView: ExpandedItem = .init() {
        didSet {
            if expandingView.show {
                expandingViewTask?.cancel()
                let duration: TimeInterval
                switch expandingView.type {
                case .music: duration = Defaults[.sneakPeekDuration]
                case .download: duration = 2
                default: duration = 3
                }
                let currentType = expandingView.type
                expandingViewTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(duration))
                    guard let self = self, !Task.isCancelled else { return }
                    self.toggleExpandingView(status: false, type: currentType)
                }
            } else {
                expandingViewTask?.cancel()
            }
        }
    }

    /// The tab the notch falls back to: the one chosen in Settings when it's
    /// still enabled, otherwise the first enabled tab. Music is always
    /// enabled, so this never returns nothing.
    func resolveDefaultView() -> NotchViews {
        let preferred = Defaults[.defaultNotchView]
        if preferred.isEnabled { return preferred }
        return NotchViews.enabledViews.first ?? .music
    }

    func showEmpty() {
        currentView = resolveDefaultView()
    }

    /// Falls back to Home when the selected tab's feature has been turned off, so disabling a
    /// feature while its tab is showing cannot strand the notch on a view with no tab button.
    func normalizeCurrentViewIfNeeded() {
        if !currentView.isEnabled { replaceBuiltInView(.music) }
    }

    // MARK: - Tab selection (built-in and extension tabs)

    /// Moves the built-in selection without leaving an open extension tab, for
    /// fallbacks when the feature behind a built-in tab is switched off.
    private func replaceBuiltInView(_ view: NotchViews) {
        let extensionTab = selectedExtensionTabID
        currentView = view
        selectedExtensionTabID = extensionTab
    }

    var extensionTabPresentation: ExtensionTabPresentation {
        Defaults[.compactMode] ? .compact : .regular
    }

    /// The selected tab, built-in or extension. Assigning an extension tab
    /// that is not installed for the current presentation is ignored.
    var tabSelection: NotchTabSelection {
        get {
            if let id = selectedExtensionTabID { return .extensionTab(id) }
            // The compact workspace shows the player for every built-in tab but the shelf.
            if extensionTabPresentation == .compact, currentView != .shelf { return .builtIn(.music) }
            return .builtIn(currentView)
        }
        set {
            switch newValue {
            case .builtIn(let view):
                currentView = view
            case .extensionTab(let id):
                guard ExtensionTabRegistry.shared.tab(for: id, presentation: extensionTabPresentation) != nil else { return }
                selectedExtensionTabID = id
            }
        }
    }

    /// Every tab the switcher offers, in order: enabled built-in tabs, then
    /// installed extension tabs. Compact mode only has room for the player,
    /// the shelf and extension tabs that support the compact presentation.
    var availableTabs: [NotchTabSelection] {
        let presentation = extensionTabPresentation
        let builtIn = presentation == .compact
            ? NotchViews.enabledViews.filter { $0 == .music || $0 == .shelf }
            : NotchViews.enabledViews
        return builtIn.map(NotchTabSelection.builtIn)
            + ExtensionTabRegistry.shared.tabs(for: presentation).map { .extensionTab($0.id) }
    }

    /// The tab bar is pointless with a single tab, so it stays hidden then.
    /// In the standard layout the shelf still governs its own tab's visibility:
    /// an enabled but empty shelf keeps the old "only when it has content"
    /// behaviour, unless "always show tabs", another opt-in tab (the Pomodoro
    /// timer, ...) or an installed extension tab needs the bar.
    var showsTabSelection: Bool {
        // Hidden on request; workspaces stay reachable from their shortcuts and swipes.
        guard !Defaults[.hideTabStrip] else { return false }
        let tabs = availableTabs
        guard tabs.count > 1 else { return false }
        if extensionTabPresentation == .compact { return true }
        if tabs.contains(where: { if case .extensionTab = $0 { true } else { false } }) { return true }
        guard Defaults[.boringShelf] else { return true }
        let hasOptInTab = NotchViews.enabledViews.contains { ![.music, .calendar, .shelf].contains($0) }
        return !ShelfStateViewModel.shared.isEmpty || alwaysShowTabs || hasOptInTab
    }

    private func reconcileExtensionTab(presentation: ExtensionTabPresentation? = nil, availableTabs: [ExtensionTab]? = nil) {
        guard let id = selectedExtensionTabID else { return }
        let mode = presentation ?? extensionTabPresentation
        let available = availableTabs.map { tabs in tabs.contains { $0.id == id && $0.supports(mode) } }
            ?? (ExtensionTabRegistry.shared.tab(for: id, presentation: mode) != nil)
        if !available { selectedExtensionTabID = nil }
    }
}
