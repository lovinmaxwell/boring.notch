//
//  NotchSettingsView.swift
//  boringNotch
//
//  Created by Alexander on 2026-09-21.
//

import Defaults
import SwiftUI

struct NotchSettingsView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared

    @Default(.gestureSensitivity) var gestureSensitivity
    @Default(.minimumHoverDuration) var minimumHoverDuration
    @Default(.notchCloseDelay) var notchCloseDelay
    @Default(.nonNotchHeight) var nonNotchHeight
    @Default(.nonNotchWidth) var nonNotchWidth
    @Default(.openNotchWidth) var openNotchWidth
    @Default(.openNotchHeight) var openNotchHeight
    // Observed because they set the narrowest allowed width.
    @Default(.showCalendar) var showCalendar
    @Default(.showMirror) var showMirror
    @Default(.nonNotchHeightMode) var nonNotchHeightMode
    @Default(.notchHeight) var notchHeight
    @Default(.notchHeightMode) var notchHeightMode
    @Default(.enableGestures) var enableGestures
    @Default(.openNotchOnHover) var openNotchOnHover
    @Default(.enableHaptics) var enableHaptics
    @Default(.hapticStrength) var hapticStrength
    @Default(.enableOpeningAnimation) var enableOpeningAnimation
    @Default(.animationSpeedMultiplier) var animationSpeedMultiplier
    @Default(.compactMode) var compactMode

    var body: some View {
        Form {
            sizingSection
            openSizeSection
            behaviorSection
            gesturesSection
            windowSection
        }
        .formStyle(.grouped)
        .accentColor(.effectiveAccent)
        .navigationTitle("Notch")
        .onChange(of: openNotchOnHover) {
            if !openNotchOnHover {
                enableGestures = true
            }
        }
    }

    private var sizingSection: some View {
        Section {
            Picker(
                selection: $notchHeightMode,
                label:
                    Text("Notch height on notch displays")
            ) {
                Text("Match real notch height")
                    .tag(WindowHeightMode.matchRealNotchSize)
                Text("Match menu bar height")
                    .tag(WindowHeightMode.matchMenuBar)
                Text("Custom height")
                    .tag(WindowHeightMode.custom)
            }
            .onChange(of: notchHeightMode) {
                switch notchHeightMode {
                case .matchRealNotchSize:
                    // Get the actual notch height from the built-in display
                    notchHeight = getRealNotchHeight()
                case .matchMenuBar:
                    notchHeight = getMenuBarHeight(hasNotch: true)
                case .custom:
                    notchHeight = 38
                }
                NotificationCenter.default.post(
                    name: Notification.Name.notchHeightChanged, object: nil)
            }
            .settingsSearchAnchor(SearchKey.notchHeight)
            if notchHeightMode == .custom {
                Slider(value: $notchHeight, in: 15...45, step: 1) {
                    Text(
                        "Custom notch size - \(notchHeight, format: .number.precision(.fractionLength(0)))",
                        comment: "Slider label showing the custom notch height."
                    )
                }
                .onChange(of: notchHeight) {
                    NotificationCenter.default.post(
                        name: Notification.Name.notchHeightChanged, object: nil)
                }
            }
            Picker("Notch height on non-notch displays", selection: $nonNotchHeightMode) {
                Text("Match menu bar height")
                    .tag(WindowHeightMode.matchMenuBar)
                Text("Custom height")
                    .tag(WindowHeightMode.custom)
            }
            .onChange(of: nonNotchHeightMode) {
                switch nonNotchHeightMode {
                case .matchMenuBar:
                    nonNotchHeight = getMenuBarHeight(hasNotch: false)
                case .matchRealNotchSize, .custom:
                    nonNotchHeight = 23
                }
                NotificationCenter.default.post(
                    name: Notification.Name.notchHeightChanged, object: nil)
            }
            .settingsSearchAnchor(SearchKey.nonNotchHeight)
            if nonNotchHeightMode == .custom {
                // Custom binding to skip values 1-14 (jump from 0 to 10)
                let sliderValue = Binding<Double>(
                    get: {
                        nonNotchHeight == 0 ? 0 : nonNotchHeight - 14
                    },
                    set: { newValue in
                        let oldValue = nonNotchHeight
                        nonNotchHeight = newValue == 0 ? 0 : newValue + 14
                        if oldValue != nonNotchHeight {
                            NotificationCenter.default.post(
                                name: Notification.Name.notchHeightChanged, object: nil)
                        }
                    }
                )

                Slider(value: sliderValue, in: 0...26, step: 1) {
                    Text(
                        "Custom notch size - \(nonNotchHeight, format: .number.precision(.fractionLength(0)))",
                        comment: "Slider label showing the custom notch height."
                    )
                }
            }
            Defaults.Toggle(key: .fullHeightIdleNotch) {
                Text("Use this height while idle on non-notch displays")
            }
            .settingsSearchAnchor(SearchKey.fullHeightIdleNotch)
            Defaults.Toggle(key: .shrinkIdleNotchOverMenuBar) {
                Text("Shrink the idle notch when it covers menu bar items (non-notch displays)")
            }
            .settingsSearchAnchor(SearchKey.shrinkIdleNotchOverMenuBar)
            Slider(value: $nonNotchWidth, in: nonNotchWidthRange, step: 5) {
                Text(
                    "Notch width on non-notch displays - \(nonNotchWidth, format: .number.precision(.fractionLength(0)))",
                    comment: "Slider label for the closed notch width on displays without a hardware notch."
                )
            }
            .onChange(of: nonNotchWidth) {
                NotificationCenter.default.post(
                    name: Notification.Name.notchHeightChanged, object: nil)
            }
        } header: {
            Text("Sizing")
        }
    }

    private var openSizeSection: some View {
        Section {
            Slider(value: $openNotchWidth, in: openNotchWidthRange, step: 10) {
                Text(
                    "Width - \(openNotchWidth, format: .number.precision(.fractionLength(0)))",
                    comment: "Slider label for the open notch width."
                )
            }
            Slider(value: $openNotchHeight, in: openNotchHeightRange, step: 5) {
                Text(
                    "Height - \(openNotchHeight, format: .number.precision(.fractionLength(0)))",
                    comment: "Slider label for the open notch height."
                )
            }
            Button {
                openNotchWidth = defaultOpenNotchSize.width
                openNotchHeight = defaultOpenNotchSize.height
            } label: {
                Text("Reset to default size", comment: "Button restoring the default open notch size.")
            }
            .disabled(openNotchWidth == defaultOpenNotchSize.width && openNotchHeight == defaultOpenNotchSize.height)
        } header: {
            Text("Open notch size", comment: "Settings section header for the open notch dimensions.")
        } footer: {
            Text(
                "Applies to the standard layout; compact mode sizes itself to its content. The notch can be narrower than 560 when the calendar and the mirror are off.",
                comment: "Footer explaining that the open notch size setting does not affect compact mode, and when it can be narrower."
            )
            .foregroundStyle(.secondary)
            .font(.caption)
        }
        .onChange(of: openNotchWidth) {
            NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
        }
        .onChange(of: openNotchHeight) {
            NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
        }
    }

    private var behaviorSection: some View {
        Section {
            Defaults.Toggle(key: .openNotchOnHover) {
                Text("Open notch on hover")
            }
            .settingsSearchAnchor(SearchKey.openOnHover)
            Defaults.Toggle(key: .enableHaptics) {
                Text("Enable haptic feedback")
            }
            .settingsSearchAnchor(SearchKey.haptics)
            if enableHaptics {
                Picker("Haptic feedback strength", selection: $hapticStrength) {
                    ForEach(HapticStrength.allCases) { strength in
                        Text(LocalizedStringKey(strength.rawValue)).tag(strength)
                    }
                }
                .sensoryFeedback(hapticStrength.sensoryFeedback, trigger: hapticStrength)
            }
            Toggle("Remember last tab", isOn: $coordinator.openLastTabByDefault)
                .settingsSearchAnchor(SearchKey.rememberLastTab)
            Defaults.Toggle(key: .closeNotchOnClickOutside) {
                Text("Close notch when clicking outside it")
            }
            .settingsSearchAnchor(SearchKey.closeOnClickOutside)
            if openNotchOnHover {
                Slider(value: $minimumHoverDuration, in: 0...1, step: 0.1) {
                    HStack {
                        Text("Hover delay")
                        Spacer()
                        Text(
                            Measurement(
                                value: minimumHoverDuration,
                                unit: UnitDuration.seconds
                            ),
                            format: .measurement(
                                width: .narrow,
                                usage: .asProvided,
                                numberFormatStyle: .number.precision(
                                    .fractionLength(1)
                                )
                            )
                        )
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: minimumHoverDuration) {
                    NotificationCenter.default.post(
                        name: Notification.Name.notchHeightChanged, object: nil)
                }
                .settingsSearchAnchor(SearchKey.hoverDelay)
            }
            Slider(
                value: Binding(
                    get: { notchCloseDelay },
                    // Whole twentieths of a second, without a tick mark for each.
                    set: { notchCloseDelay = ($0 * 20).rounded() / 20 }
                ),
                in: NotchHoverTiming.closeDelayRange
            ) {
                HStack {
                    Text("Close delay")
                    Spacer()
                    Text(
                        Measurement(value: notchCloseDelay, unit: UnitDuration.seconds),
                        format: .measurement(
                            width: .narrow,
                            usage: .asProvided,
                            numberFormatStyle: .number.precision(.fractionLength(2))
                        )
                    )
                    .foregroundStyle(.secondary)
                }
            }
            .help("How long the notch stays open after the pointer leaves it.")
            .settingsSearchAnchor(SearchKey.closeDelay)
            Toggle("Notch animation", isOn: $enableOpeningAnimation)
                .settingsSearchAnchor(SearchKey.animation)
            if enableOpeningAnimation {
                Slider(value: $animationSpeedMultiplier, in: 0.1...2.01, step: 0.1) {
                    HStack {
                        Text("Animation speed")
                        Spacer()
                        Text(
                            "\(animationSpeedMultiplier, format: .number.precision(.fractionLength(1)))x",
                            comment: "Animation speed multiplier."
                        )
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsSearchAnchor(SearchKey.animationSpeed)
            }
            Defaults.Toggle(key: .compactMode) {
                Text("Compact mode")
            }
            .settingsSearchAnchor(SearchKey.compactMode)
            if !compactMode {
                Defaults.Toggle(key: .floatingTabsInStandardMode) {
                    Text("Floating tabs in standard mode")
                }
                .help("Place standard-mode tabs below the notch. Compact mode always uses floating tabs.")
                .settingsSearchAnchor(SearchKey.floatingTabs)
                defaultTabPicker
            }
        } header: {
            Text("Behavior")
        } footer: {
            Text("Compact mode shows a smaller opened notch with the music player, the shelf and extensions with compact layouts, switched from tabs below the notch. Floating tabs sit below the opened notch in either mode.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Picks the tab the notch opens on. Only tabs enabled elsewhere in
    /// Settings are offered — the music tab is always available.
    @ViewBuilder
    private var defaultTabPicker: some View {
        let enabled = NotchViews.enabledViews
        if enabled.count > 1 {
            Picker(selection: defaultNotchViewBinding) {
                ForEach(enabled) { view in
                    Label {
                        Text(view.localizedTitle)
                    } icon: {
                        Image(systemName: view.tabIcon)
                    }
                    .tag(view)
                }
            } label: {
                Text("Open notch on")
            }
        }
    }

    /// Keeps the stored default valid: switching a tab off in Settings must not
    /// leave the notch pointing at a tab that no longer renders.
    private var defaultNotchViewBinding: Binding<NotchViews> {
        Binding(
            get: {
                let stored = Defaults[.defaultNotchView]
                return stored.isEnabled ? stored : (NotchViews.enabledViews.first ?? .music)
            },
            set: { Defaults[.defaultNotchView] = $0 }
        )
    }

    private var gesturesSection: some View {
        Section {
            Defaults.Toggle(key: .enableGestures) {
                Text("Enable gestures")
            }
                .disabled(!openNotchOnHover)
                .settingsSearchAnchor(SearchKey.gestures)
            if enableGestures {
                Defaults.Toggle(key: .enableHorizontalMediaGestures) {
                    Text("Change media with horizontal gestures")
                }
                .settingsSearchAnchor(SearchKey.horizontalMediaGestures)
                Defaults.Toggle(key: .closeGestureEnabled) {
                    Text("Close gesture")
                }
                .settingsSearchAnchor(SearchKey.closeGesture)
                Defaults.Toggle(key: .enableTabSwipeGesture) {
                    Text("Swipe horizontally to switch tabs")
                }
                .settingsSearchAnchor(SearchKey.tabSwipeGesture)
                Slider(value: $gestureSensitivity, in: 100...300, step: 100) {
                    HStack {
                        Text("Gesture sensitivity")
                        Spacer()
                        Text(
                            Defaults[.gestureSensitivity] == 100
                                ? "High" : Defaults[.gestureSensitivity] == 200 ? "Medium" : "Low"
                        )
                        .foregroundStyle(.secondary)
                    }
                }
                .settingsSearchAnchor(SearchKey.gestureSensitivity)
            }
            Defaults.Toggle(key: .normalizeGestureDirection) {
                Text("Normalize gesture direction")
            }
            .settingsSearchAnchor(SearchKey.normalizeGestureDirection)
        } header: {
            HStack {
                Text("Gestures")
                customBadge(text: "Beta")
            }
        } footer: {
            Text(
                "Two-finger swipe up on notch to close, two-finger swipe down on notch to open when **Open notch on hover** option is disabled"
            )
            .multilineTextAlignment(.trailing)
            .foregroundStyle(.secondary)
            .font(.caption)
        }
    }

    private var windowSection: some View {
        Section {
            Defaults.Toggle(key: .enableShadow) {
                Text("Enable window shadow")
            }
            .settingsSearchAnchor(SearchKey.shadow)
            Defaults.Toggle(key: .cornerRadiusScaling) {
                Text("Scale corner radius for closed notch")
            }
            .settingsSearchAnchor(SearchKey.cornerRadiusScaling)
            Defaults.Toggle(key: .extendHoverArea) {
                Text("Extend hover area")
            }
            .settingsSearchAnchor(SearchKey.extendHoverArea)
            Defaults.Toggle(key: .hideTitleBar) {
                Text("Hide title bar")
            }
            .settingsSearchAnchor(SearchKey.hideTitleBar)
            Defaults.Toggle(key: .showOnLockScreen) {
                Text("Show notch on lock screen")
            }
            .settingsSearchAnchor(SearchKey.showOnLockScreen)
            Defaults.Toggle(key: .enableUnlockAnimation) {
                Text("Lock animation on unlock")
            }
            .settingsSearchAnchor(SearchKey.unlockAnimation)
            Defaults.Toggle(key: .hideFromScreenRecording) {
                Text("Hide from screen recording")
            }
            .settingsSearchAnchor(SearchKey.hideFromScreenRecording)
            Defaults.Toggle(key: .hideNonNotchedFromMissionControl) {
                Text("Hide windows on non-notch displays from Mission Control")
            }
            .settingsSearchAnchor(SearchKey.hideNonNotchedFromMissionControl)
        } header: {
            Text("Window")
        }
    }
}

extension NotchSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case notchHeight
        case nonNotchHeight
        case fullHeightIdleNotch
        case shrinkIdleNotchOverMenuBar
        case openOnHover
        case haptics
        case rememberLastTab
        case closeOnClickOutside
        case hoverDelay
        case closeDelay
        case animation
        case animationSpeed
        case compactMode
        case floatingTabs
        case gestures
        case horizontalMediaGestures
        case closeGesture
        case tabSwipeGesture
        case gestureSensitivity
        case normalizeGestureDirection
        case shadow
        case cornerRadiusScaling
        case extendHoverArea
        case hideTitleBar
        case showOnLockScreen
        case unlockAnimation
        case hideFromScreenRecording
        case hideNonNotchedFromMissionControl

        static let tab = SettingsTab.notch

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .notchHeight: .init("Notch height on notch displays", section: "Sizing")
            case .nonNotchHeight: .init("Notch height on non-notch displays", section: "Sizing")
            case .fullHeightIdleNotch: .init("Use this height while idle on non-notch displays", section: "Sizing")
            case .shrinkIdleNotchOverMenuBar: .init("Shrink the idle notch when it covers menu bar items (non-notch displays)", section: "Sizing")
            case .openOnHover: .init("Open notch on hover", section: "Behavior")
            case .haptics: .init("Enable haptic feedback", section: "Behavior")
            case .rememberLastTab: .init("Remember last tab", section: "Behavior")
            case .closeOnClickOutside: .init("Close notch when clicking outside it", section: "Behavior")
            case .hoverDelay: .init("Hover delay", section: "Behavior", revealedBy: .openOnHover)
            case .closeDelay: .init("Close delay", section: "Behavior", keywords: ["stay open", "leave"])
            case .animation: .init("Notch animation", section: "Behavior")
            case .animationSpeed: .init("Animation speed", section: "Behavior", revealedBy: .animation)
            case .compactMode: .init("Compact mode", section: "Behavior")
            case .floatingTabs: .init("Floating tabs in standard mode", section: "Behavior")
            case .gestures: .init("Enable gestures", section: "Gestures")
            case .horizontalMediaGestures:
                .init("Change media with horizontal gestures", section: "Gestures", revealedBy: .gestures)
            case .closeGesture: .init("Close gesture", section: "Gestures", revealedBy: .gestures)
            case .tabSwipeGesture: .init("Swipe horizontally to switch tabs", section: "Gestures", revealedBy: .gestures)
            case .gestureSensitivity: .init("Gesture sensitivity", section: "Gestures", revealedBy: .gestures)
            case .normalizeGestureDirection: .init("Normalize gesture direction", section: "Gestures")
            case .shadow: .init("Enable window shadow", section: "Window")
            case .cornerRadiusScaling: .init("Scale corner radius for closed notch", section: "Window")
            case .extendHoverArea: .init("Extend hover area", section: "Window")
            case .hideTitleBar: .init("Hide title bar", section: "Window")
            case .showOnLockScreen: .init("Show notch on lock screen", section: "Window")
            case .unlockAnimation: .init("Lock animation on unlock", section: "Window")
            case .hideFromScreenRecording: .init("Hide from screen recording", section: "Window")
            case .hideNonNotchedFromMissionControl:
                .init("Hide windows on non-notch displays from Mission Control", section: "Window")
            }
        }
    }
}
