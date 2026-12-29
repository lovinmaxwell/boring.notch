// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  ContentView.swift
//  boringNotchApp
//
//  Created by Harsh Vardhan Goswami  on 02/08/24
//  Modified by Richard Kunkli on 24/08/2024.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI
import SwiftUIIntrospect
import UniformTypeIdentifiers

@MainActor
struct ContentView: View {
    /// Native extension tab views report focus and child windows through this
    /// scope, so the notch stays open while they own input.
    let extensionTabInput: ExtensionTabInputScope?
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var agentsManager = AgentsManager.shared
    @ObservedObject var pdfSummaryState = AppleIntelligencePDFSummaryState.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var networkModel = NetworkStatusViewModel.shared
    @ObservedObject var recordingManager = ScreenRecordingManager.shared

    @ObservedObject var brightnessManager = BrightnessManager.shared
    @ObservedObject var volumeManager = VolumeManager.shared
    @ObservedObject var capsLockManager = CapsLockManager.shared
    @ObservedObject var notificationManager = SystemNotificationManager.shared
    @ObservedObject var meetingManager = MeetingAlertManager.shared
    @ObservedObject var microphoneMonitor = MicrophoneActivityMonitor.shared
    @ObservedObject var eyeBreakReminder = EyeBreakReminderManager.shared
    @ObservedObject private var downloadsMonitor = DownloadsMonitor.shared
    @ObservedObject private var activityCenter = LiveActivityCenter.shared
    @ObservedObject private var extensionTabs = ExtensionTabRegistry.shared
    @Default(.compactMode) private var compactMode
    @Default(.floatingTabsInStandardMode) private var floatingTabsInStandardMode
    @Default(.showSecondActivityBubble) private var showSecondActivityBubble
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Measured width of the extension activity on top, which sizes the chin.
    @State private var extensionActivityWidth: CGFloat = 0
    @State private var isHoveringTabs = false
    /// Which entry of the closed-notch activity stack is on top.
    @State private var activityIndex: Int = 0
    @ObservedObject var dailyPlanningManager = DailyPlanningManager.shared
    @ObservedObject var caffeineManager = CaffeineManager.shared
    @State private var hoverTask: Task<Void, Never>?
    @State private var isHovering: Bool = false
    /// The notch opened by itself for a notification (notificationAutoExpand)
    /// and should close again when that notification is gone.
    @State private var isNotificationAutoOpened = false
    @State private var hasLyricsBelowNotch = false
    @State private var anyDropDebounceTask: Task<Void, Never>?

    @State private var gestureProgress: CGFloat = .zero
    @State private var horizontalMediaGestureTriggered = false
    @State private var horizontalMediaGestureFeedback: CGFloat = .zero
    @State private var isHoveringMusicArea = false

    @State private var haptics: Bool = false

    @ObservedObject var notchAvoidance = NotchAvoidanceController.shared
    @State private var albumArtOpacity: Double = 1.0
    @State private var albumArtFadeTask: Task<Void, Never>?

    @Namespace var albumArtNamespace

    @Default(.showNotHumanFace) var showNotHumanFace
    @Default(.hapticStrength) var hapticStrength
    @Default(.menuBarCollisionBehavior) var menuBarCollisionBehavior
    @Default(.useCustomBorderColor) var useCustomBorderColor
    @Default(.customBorderColorData) var customBorderColorData
    @Default(.notchBorderWidth) var notchBorderWidth
    @Default(.cornerRadiusScaling) var cornerRadiusScaling
    @Default(.showNotchVisualizer) var showNotchVisualizer
    @Default(.fullscreenShownActivities) var fullscreenShownActivities
    @Default(.hideNowPlayingWhenPlayerFrontmost) private var hideNowPlayingWhenPlayerFrontmost
    @Default(.closedNotchQuickControls) private var closedNotchQuickControls
    /// The pointer is on the closed music activity's artwork or spectrum (quick controls on).
    @State private var isOverQuickControl = false
    /// Hover-opening waits until then: the song peek the artwork brought up is showing.
    @State private var quickControlHoldUntil: Date = .distantPast
    @ObservedObject private var frontmostApp = FrontmostAppObserver.shared
    @Default(.notchVisualizerBreathing) var notchBreathing
    @Default(.realtimeAudioWaveform) var realtimeAudioWaveform
    @ObservedObject var audioCapture = AudioCaptureManager.shared
    @Default(.enableGestures) private var enableGestures
    @Default(.enableTabSwipeGesture) private var enableTabSwipeGesture

    /// Delayed mirror of notchState == .closed so the border's shoulder curves only
    /// appear after the close spring animation has mostly finished.
    @State private var notchVisuallyClosedForCurves: Bool = true

    private var isMenuBarCollisionActive: Bool {
        vm.notchState == .closed
            && vm.menuBarCollisionDetected
            && menuBarCollisionBehavior != .off
            && (musicManager.isPlaying || !musicManager.isPlayerIdle)
            && coordinator.musicLiveActivityEnabled
            && !vm.fullscreenHiding
    }

    var shouldHideNowPlayingForMenuBar: Bool {
        isMenuBarCollisionActive && menuBarCollisionBehavior == .hide
    }

    private var shouldMakeNowPlayingTransparentForMenuBar: Bool {
        isMenuBarCollisionActive && menuBarCollisionBehavior == .transparent
    }

    @Default(.musicLiveActivityMargin) private var musicLiveActivityMarginSetting
    private var musicMargin: MusicLiveActivityMargin { .init(musicLiveActivityMarginSetting) }
    @Default(.showClockWithoutNotch) var showClockWithoutNotch
    @Default(.fullHeightIdleNotch) var fullHeightIdleNotch
    @Default(.shrinkIdleNotchOverMenuBar) private var shrinkIdleNotch
    @Default(.sneakPeekInMenuBarWithoutNotch) private var peekKeptInMenuBar
    @Default(.albumArtDisplayMode) var albumArtDisplayMode
    @Default(.showMuteIndicator) var showMuteIndicator
    @ObservedObject var pomodoro = PomodoroManager.shared
    @ObservedObject var timerCenter = TimerCenter.shared

    // Observed so the view re-lays out when the open notch size changes in Settings.
    @Default(.openNotchWidth) var openNotchWidthSetting
    @Default(.openNotchHeight) var openNotchHeightSetting
    @Default(.notchFinish) private var notchFinish
    @Default(.glassLevel) private var glassLevel
    @Default(.glassFrostLevel) private var glassFrostLevel
    @Default(.glassClearLevel) private var glassClearLevel
    @Default(.tintedGlass) private var tintedGlass

    // Resolve this for each interaction so slider changes apply immediately.
    private var animationSpring: Animation { StandardAnimations.interactive }

    private let extendedHoverPadding: CGFloat = 30
    private let zeroHeightHoverPadding: CGFloat = 10
    private let nowPlayingFallbackNoticeWidth: CGFloat = 330

    /// Constant across every pass; rebuilding the array per body was pure churn.
    private static let dropContentTypes: [UTType] = [.fileURL, .url, .utf8PlainText, .plainText, .data]

    init(extensionTabInput: ExtensionTabInputScope? = nil) {
        self.extensionTabInput = extensionTabInput
    }

    // MARK: - Corner Radius Scaling
    private var cornerRadiusScaleFactor: CGFloat? {
        guard Defaults[.cornerRadiusScaling] else { return nil }
        let effectiveHeight = displayClosedNotchHeight
        guard effectiveHeight > 0 else { return nil }
        return effectiveHeight / 38.0
    }

    /// Compact mode gets a rounder opened shape (35 vs 19) — at its smaller
    /// size the standard radius reads square rather than pill-like.
    private var openedInsets: (top: CGFloat, bottom: CGFloat) {
        Defaults[.compactMode] ? compactCornerRadiusInsets.opened : cornerRadiusInsets.opened
    }

    private func topCornerRadius(scaledBy scaleFactor: CGFloat?) -> CGFloat {
        // If the notch is open, return the opened radius.
        if vm.notchState == .open {
            return openedInsets.top
        }

        if isShowingPendingWorkflowNotification {
            return 12
        }

        // For the closed notch, scale if enabled
        let baseClosedTop = cornerRadiusInsets.closed.top
        guard let scaleFactor else {
            return displayClosedNotchHeight > 0 ? baseClosedTop : 0
        }
        return max(0, baseClosedTop * scaleFactor)
    }

    /// Bars show only for the small notch, while real-time audio capture is running.
    private var showBarsVisualizer: Bool {
        showNotchVisualizer && realtimeAudioWaveform && audioCapture.isCapturing
            && vm.notchState == .closed && !isHovering && musicManager.isPlaying && !musicHiddenByFullscreen
            && !nowPlayingStepsAside
    }

    /// The player app is in front and the user hides Now Playing then.
    private var nowPlayingStepsAside: Bool {
        FrontmostAppObserver.hidesNowPlaying(
            enabled: hideNowPlayingWhenPlayerFrontmost,
            playerBundleID: musicManager.bundleIdentifier,
            frontmostBundleID: frontmostApp.bundleIdentifier
        )
    }

    private var barsHorizontalInset: CGFloat {
        topCornerRadius + cornerRadiusInsets.closed.bottom * (cornerRadiusScaleFactor ?? 1)
    }

    private var topCornerRadius: CGFloat {
        topCornerRadius(scaledBy: cornerRadiusScaleFactor)
    }

    private var currentBottomCornerRadius: CGFloat {
        // Scale bottom corner radius for closed notch shape when scaling is enabled.
        let scaleFactor = cornerRadiusScaleFactor
        let baseClosedBottom = cornerRadiusInsets.closed.bottom

        if vm.notchState == .open {
            return openedInsets.bottom
        } else if isShowingPendingWorkflowNotification {
            return 12
        } else if let scaleFactor {
            return max(0, baseClosedBottom * scaleFactor)
        } else {
            return displayClosedNotchHeight > 0 ? baseClosedBottom : 0
        }
    }

    private var currentNotchShape: NotchShape {
        NotchShape(
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: currentBottomCornerRadius
        )
    }

    /// The side that's drawn back to the hardware's notch, for the pointer comes in from there.
    private var revealedSide: NotchSide? {
        // What's only there for a moment isn't taken away.
        guard
            vm.notchState == .closed, !coordinator.helloAnimationRunning,
            !coordinator.expandingView.show, !coordinator.shouldShowSneakPeek(on: vm.screenUUID)
        else {
            return nil
        }
        return notchAvoidance.revealedSide(screenUUID: vm.screenUUID)
    }

    private func recordClosedWidth(_ width: CGFloat) {
        guard NotchAvoidanceController.isSupported, vm.notchState == .closed, !isNotchNarrow else { return }
        Task { @MainActor in
            notchAvoidance.updateClosedWidth(width, screenUUID: vm.screenUUID)
        }
    }

    private func revealing<S: Shape>(_ shape: S) -> NotchRevealShape<S> {
        NotchRevealShape(shape, extents: notchAvoidance.notchExtents(screenUUID: vm.screenUUID), revealed: revealedSide)
    }

    /// Whether a live activity has to make way for menu bar items beside the notch.
    private var isNotchNarrow: Bool {
        notchAvoidance.isNarrow(screenUUID: vm.screenUUID)
    }

    private var closedHorizontalPadding: CGFloat {
        isNotchNarrow ? cornerRadiusInsets.closed.top : cornerRadiusInsets.closed.bottom
    }

    /// How wide the closed notch is without a live activity. `closedNotchSize` is 4 points wider
    /// than the hardware's notch, which a narrow one isn't to exceed.
    private var emptyNotchWidth: CGFloat {
        isNotchNarrow
            ? vm.closedNotchSize.width - 4 - 2 * closedHorizontalPadding
            : vm.closedNotchSize.width - 20
    }

    /// Dynamic Glass keeps its configured transparency in Low Power Mode.
    private var notchSurface: NotchFinish {
        guard vm.notchState == .open,
              notchFinish != .black,
              liquidGlassAvailable
        else {
            return .black
        }
        return notchFinish
    }

    /// Closed-notch activities, newest first. A notification sits in front of
    /// music, so an incoming message takes over the display; when it expires
    /// it drops out of this list on its own and music comes back — no
    /// explicit "restore previous activity" bookkeeping needed.
    private var liveActivities: [LiveActivityItem] {
        var items: [LiveActivityItem] = []

        if let notification = notificationManager.activeNotification {
            items.append(.notification(notification))
        }

        // A finished countdown wants attention; running ones sit in front of music like
        // the focus timer, paused ones behind it.
        let countdowns = Defaults[.timersEnabled] ? timerCenter.ordered : []
        let showsCountdowns = Defaults[.timersShowInClosedNotch]
        items += countdowns.filter(\.isFinished).map { .countdown($0.id) }

        // A break lasts seconds, so it goes ahead of everything that can wait.
        if let eyeBreak = eyeBreakReminder.banner {
            items.append(.eyeBreak(eyeBreak))
        }

        if agentsManager.showsLiveActivity {
            items.append(.agents)
        }

        if let meeting = meetingManager.alert {
            items.append(.meeting(meeting))
        }
        if microphoneMonitor.isMicrophoneActive {
            items.append(.microphone)
        }

        let extensionItems = extensionActivities
        items += extensionItems.beforeMusic

        let musicIsShowing = (!coordinator.expandingView.show || coordinator.expandingView.type == .music)
            && (musicManager.isPlaying || !musicManager.isPlayerIdle)
            && coordinator.musicLiveActivityEnabled
            && !nowPlayingStepsAside
        // The inline song-change peek is drawn inside the music pill, so it
        // has to bring the pill with it even when the persistent live
        // activity is turned off — otherwise the peek never appears.
        // A running timer sits in front of music; a paused one goes behind it
        // so it stays one swipe away without hiding what's playing.
        let timerIsShowing = showsPomodoroActivity
        let timerFirst = pomodoro.isRunning
            || (coordinator.expandingView.show && coordinator.expandingView.type == .pomodoro)
        if timerIsShowing && timerFirst {
            items.append(.pomodoro)
        }
        if showsCountdowns {
            items += countdowns.filter(\.isRunning).map { .countdown($0.id) }
        }
        if (musicIsShowing || showingInlineMusicPeek) && !shouldHideNowPlayingForMenuBar {
            items.append(.music)
        }
        items += extensionItems.afterMusic
        if timerIsShowing && !timerFirst {
            items.append(.pomodoro)
        }
        if showsCountdowns {
            items += countdowns.filter { !$0.isRunning && !$0.isFinished }.map { .countdown($0.id) }
        }
        if caffeineManager.isActive && Defaults[.caffeineEnabled] && !coordinator.expandingView.show {
            items.append(.keepAwake)
        }

        return FullscreenPolicy.visibleActivities(
            items, fullscreenHiding: vm.fullscreenHiding, shown: fullscreenShownActivities)
    }

    /// Whether `kind` may show now: always, unless a full-screen app hides the notch and the
    /// user has not let `kind` through.
    func allowedOverFullscreen(_ kind: FullscreenActivityKind) -> Bool {
        FullscreenPolicy.allows(kind, fullscreenHiding: vm.fullscreenHiding, shown: fullscreenShownActivities)
    }

    /// Music content (pill, peeks, progress, spectrum) is hidden by a full-screen app.
    var musicHiddenByFullscreen: Bool {
        vm.hideOnClosed || !allowedOverFullscreen(.music)
    }

    /// Closed-notch content the user lets through over full-screen apps is on screen, so the
    /// notch has to stay visible while a full-screen app would otherwise hide it.
    private var showsFullscreenAllowedContent: Bool {
        guard vm.fullscreenHiding, vm.notchState == .closed else { return false }
        if !liveActivities.isEmpty { return true }
        if showsPowerNotice || showBluetoothActivity { return true }
        if coordinator.shouldShowSneakPeek(on: vm.screenUUID),
           coordinator.sneakPeekState(for: vm.screenUUID).type != .music,
           allowedOverFullscreen(.systemIndicators) {
            return true
        }
        return showsRecordingActivity
    }

    private var showsPowerNotice: Bool {
        coordinator.expandingView.type == .battery
            && coordinator.expandingView.show
            && Defaults[.showPowerStatusNotifications]
            && allowedOverFullscreen(.powerAndBluetooth)
    }

    private var showsRecordingActivity: Bool {
        (!coordinator.expandingView.show || coordinator.expandingView.type == .recording)
            && vm.notchState == .closed
            && (recordingManager.isRecording || !recordingManager.isRecorderIdle)
            && Defaults[.enableScreenRecordingDetection]
            && allowedOverFullscreen(.screenRecording)
    }

    /// The volume or brightness indicator (not the music peek) may show.
    private var systemIndicatorAllowed: Bool {
        allowedOverFullscreen(.systemIndicators)
    }

    private var activityContext: LiveActivityContext {
        LiveActivityContext(
            displayID: vm.screenUUID ?? NSScreen.main?.displayUUID,
            isPresentationEnabled: allowedOverFullscreen(.extensions)
        )
    }

    /// Activities registered by installed extensions, in the shared center's
    /// order and split around the built-in music activity: the ones the center
    /// ranks above music go in front of it. Built-in activities registered by
    /// BuiltinLiveActivitySource are drawn natively by this view instead.
    private var extensionActivities: (beforeMusic: [LiveActivityItem], afterMusic: [LiveActivityItem]) {
        let builtInNamespace = BuiltinLiveActivityID.music.namespace
        let ordered = activityCenter.service.snapshot(in: activityContext).activities
        guard ordered.contains(where: { $0.id.namespace != builtInNamespace }) else { return ([], []) }
        let musicRank = ordered.firstIndex { $0.id == BuiltinLiveActivityID.music } ?? ordered.endIndex
        var before: [LiveActivityItem] = []
        var after: [LiveActivityItem] = []
        for (rank, descriptor) in ordered.enumerated() where descriptor.id.namespace != builtInNamespace {
            if rank < musicRank {
                before.append(.extensionActivity(descriptor.id))
            } else {
                after.append(.extensionActivity(descriptor.id))
            }
        }
        return (before, after)
    }

    /// An installed extension's tab is open in the notch. Its native controls
    /// own pointer, scroll and drop gestures inside the tab.
    private var isExtensionTabVisible: Bool {
        guard vm.notchState == .open, notificationManager.activeNotification == nil,
              let id = coordinator.selectedExtensionTabID else { return false }
        return extensionTabs.tab(for: id, presentation: tabPresentation) != nil
    }

    private var tabPresentation: ExtensionTabPresentation { compactMode ? .compact : .regular }

    private var workspaceLayout: NotchWorkspaceLayout {
        NotchWorkspaceLayout(
            compactMode: compactMode,
            standardSize: vm.notchSize,
            horizontalInset: openedInsets.top + 12,
            topClearance: compactMode ? (vm.hasNotch ? displayClosedNotchHeight : 11) : max(38, displayClosedNotchHeight)
        )
    }

    /// Compact mode always floats the tab switcher below the notch; the
    /// standard layout does so only when the user asks for it.
    private var usesFloatingTabs: Bool { compactMode || floatingTabsInStandardMode }

    private var showsFloatingTabs: Bool {
        vm.notchState == .open && usesFloatingTabs
            && !coordinator.screenLocked
            && notificationManager.activeNotification == nil
            && meetingManager.alert == nil
            && eyeBreakReminder.banner == nil
            && timerEndCard == nil
            && finishedDownloadCard == nil
            && !dailyPlanningManager.isPresenting
            && coordinator.showsTabSelection
    }

    /// The card of a countdown that just ended (Stop / Repeat), shown in the open notch.
    private var timerEndCard: CountdownTimer? {
        Defaults[.timersEnabled] ? timerCenter.endCard : nil
    }

    private var showsPomodoroActivity: Bool {
        guard Defaults[.enablePomodoro], Defaults[.pomodoroShowInClosedNotch] else { return false }
        if coordinator.expandingView.show {
            return coordinator.expandingView.type == .pomodoro
        }
        return pomodoro.isActive
    }

    /// A notification is a glance, not a workspace — it doesn't need the full
    /// height the home/shelf tabs are sized for, and stretching to fill it
    /// just surrounds two lines of text with empty black.
    /// nil means "size to content".
    ///
    /// Compact mode must use nil: this frame bounds hit-testing as well as
    /// layout, so any value shorter than the content leaves the transport
    /// row outside the hover region — moving toward the buttons registered
    /// as a hover-exit and closed the notch. The compact panel's height is
    /// controlled by its own internal padding instead, which is the honest
    /// lever anyway.
    private var openNotchHeight: CGFloat? {
        if let notification = notificationManager.activeNotification {
            // A message card adds a row of actions or a reply field.
            return MessageCardContent.card(for: notification) != nil ? 158 : 132
        }
        // A meeting card is a glance with one button, same as a notification;
        // stretching it to the full panel height surrounds two lines of text
        // with empty black.
        if meetingManager.alert != nil { return 118 }
        if eyeBreakReminder.banner != nil { return 118 }
        if timerEndCard != nil { return 118 }
        if finishedDownloadCard != nil { return 118 }
        return Defaults[.compactMode] ? nil : vm.notchSize.height
    }

    /// Compact mode drops the tab bar along with the tabs it switches
    /// between — there's only the player to show, so a switcher would have
    /// nothing to switch to. Also what keeps the panel narrow, since the
    /// header spans the full notch width.
    private var showsHeader: Bool {
        vm.notchState == .open
            && notificationManager.activeNotification == nil
            && meetingManager.alert == nil
            && eyeBreakReminder.banner == nil
            && timerEndCard == nil
            && finishedDownloadCard == nil
            && !Defaults[.compactMode]
    }

    /// Downloads that just finished, offered with open / reveal / shelf buttons. Not over the
    /// Shelf: a file drag opens the Shelf, and the card must not take the drop target away.
    private var finishedDownloadCard: [DownloadsMonitor.Finished]? {
        guard coordinator.currentView != .shelf else { return nil }
        let downloads = downloadsMonitor.cardDownloads
        return downloads.isEmpty ? nil : downloads
    }

    /// The activity currently on top of the stack — what the chin has to be
    /// sized for.
    private var selectedActivity: LiveActivityItem? {
        let items = liveActivities
        guard !items.isEmpty else { return nil }
        return items[min(max(activityIndex, 0), items.count - 1)]
    }

    private enum ClosedNotchContent: Equatable {
        case hello
        case nowPlayingFallback
        case batteryStatus
        case bluetoothStatus
        case osd(SneakContentType)
        case activities([LiveActivityItem])
        case face
        case idle
    }

    private var closedNotchContent: ClosedNotchContent {
        if coordinator.helloAnimationRunning { return .hello }
        if nowPlayingFallbackNoticeActive { return .nowPlayingFallback }
        if showsPowerNotice {
            return .batteryStatus
        }
        if showBluetoothActivity {
            return .bluetoothStatus
        }
        if coordinator.shouldShowSneakPeek(on: vm.screenUUID),
           systemIndicatorAllowed || coordinator.sneakPeekState(for: vm.screenUUID).type == .music {
            return .osd(coordinator.sneakPeekState(for: vm.screenUUID).type)
        }
        let activities = liveActivities
        if !activities.isEmpty, !vm.hideOnClosed {
            return .activities(activities)
        }
        if !coordinator.expandingView.show,
           !musicManager.isPlaying,
           musicManager.isPlayerIdle,
           Defaults[.showNotHumanFace],
           !vm.fullscreenHiding {
            return .face
        }
        return .idle
    }

    /// Whether a closed notch with nothing to show on a display without a notch steps aside for
    /// the menu bar items under it.
    private var idleNotchYields: Bool {
        guard shrinkIdleNotch, vm.notchState == .closed, !vm.hasNotch, vm.idleNotchCoversMenuBar else {
            return false
        }
        switch closedNotchContent {
        case .idle, .face: break
        default: return false
        }
        return !showsRecordingActivity
            && !isShowingPendingWorkflowNotification
            && !(capsLockManager.isOn && Defaults[.showCapsLockIndicator])
    }

    private var showBluetoothActivity: Bool {
        coordinator.expandingView.show && coordinator.expandingView.type == .bluetooth
            && vm.notchState == .closed && Defaults[.showBluetoothAccessories]
            && allowedOverFullscreen(.powerAndBluetooth)
    }

    /// The sneak peek style on this view's display.
    var screenSneakPeekStyle: SneakPeekStyle {
        effectiveSneakPeekStyle(Defaults[.sneakPeekStyles], hasNotch: vm.hasNotch, keptInMenuBar: peekKeptInMenuBar)
    }

    private var computedChinWidth: CGFloat {
        var chinWidth: CGFloat = vm.closedNotchSize.width

        if isShowingPendingWorkflowNotification {
            chinWidth += 246
        } else if shouldDisplayNowPlayingFallbackNotice {
            chinWidth = nowPlayingFallbackNoticeWidth
        } else if showsPowerNotice && vm.notchState == .closed {
            chinWidth = 640
        } else if coordinator.expandingView.type == .network && coordinator.expandingView.show
            && vm.notchState == .closed
        {
            chinWidth = networkModel.preferredNotificationWidth
        } else if showBluetoothActivity {
            chinWidth = 640
        } else if vm.notchState == .closed, !vm.hideOnClosed, !isNotchNarrow, let activity = selectedActivity {
            // Sized for whichever activity is actually on top, not for
            // whichever happens to exist — otherwise swiping to music while a
            // notification is still in the stack leaves the chin at the
            // notification's width.
            switch activity {
            case .notification, .agents:
                chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
            case .meeting, .eyeBreak:
                // Glyph on one wing, "in 2 min" (or the break countdown) on
                // the other; the text side is the wider of the two.
                chinWidth += (2 * max(44, 2.4 * max(0, displayClosedNotchHeight - 12)) + 20)
            case .microphone:
                chinWidth += (2 * max(0, displayClosedNotchHeight - 12) + 20)
            case .music:
                chinWidth += (2 * max(0, displayClosedNotchHeight - 12) + 2 * musicMargin.total - 6)
                // The inline song-change peek widens the pill itself, so the
                // chin has to grow with it — otherwise the hover region is
                // narrower than what's on screen.
                if showingInlineMusicPeek {
                    chinWidth += 2 * inlineMusicPeekLabelWidth
                }
            case .pomodoro:
                chinWidth += 2 * PomodoroLiveActivity.sideWidth + 20 + 2 * musicMargin.inner
            case .countdown:
                chinWidth += 2 * CountdownLiveActivity.sideWidth + 20 + 2 * musicMargin.inner
            case .keepAwake:
                chinWidth += (2 * max(0, displayClosedNotchHeight - 12) + 20)
            case .extensionActivity:
                chinWidth = max(chinWidth, extensionActivityWidth + 2 * cornerRadiusInsets.closed.bottom)
            }
        } else if !coordinator.expandingView.show && vm.notchState == .closed
            && (!musicManager.isPlaying && musicManager.isPlayerIdle) && Defaults[.showNotHumanFace]
            && !vm.fullscreenHiding && !isNotchNarrow && !idleNotchYields {
            chinWidth += (2 * max(0, displayClosedNotchHeight - 12) + 20)
        }

        return chinWidth
    }

    private var shouldDisplayNowPlayingFallbackNotice: Bool {
        vm.notchState == .closed && nowPlayingFallbackNoticeActive
    }

    private var nowPlayingFallbackNoticeActive: Bool {
        guard musicManager.nowPlayingNotice != nil else { return false }

        let selectedScreen = NSScreen.screen(withUUID: coordinator.selectedScreenUUID)
        let targetScreenUUID = selectedScreen?.displayUUID ?? NSScreen.main?.displayUUID
        let currentScreen = vm.screenUUID.flatMap { NSScreen.screen(withUUID: $0) }
        let isConnected = vm.screenUUID == nil || currentScreen != nil
        let isTargetDisplay = vm.screenUUID == nil || vm.screenUUID == targetScreenUUID

        return isConnected
            && isTargetDisplay
            && !isNotchHeightZero
    }

    // If the closed notch height is 0 (any display/setting), display a 10pt nearly-invisible notch
    // instead of fully hiding it. This preserves layout while avoiding visual artifacts.
    private var isNotchHeightZero: Bool { vm.effectiveClosedNotchHeight == 0 }

    private var displayClosedNotchHeight: CGFloat {
        // Read once: effectiveClosedNotchHeight does a screen lookup, and this
        // property is hit a dozen-plus times per body pass.
        let height = vm.effectiveClosedNotchHeight
        return height == 0 ? 10 : height
    }

    /// Whether the media progress bar should currently be shown. Gated on the
    /// notch being in its idle state (closed and not hovered) so the bar fades
    /// out before the notch expands and only returns once it has settled back.
    private var isProgressBarVisible: Bool {
        vm.notchState == .closed
            && !isHovering
            && !musicHiddenByFullscreen
            && !nowPlayingStepsAside
            && musicManager.isPlaying
            && musicManager.songDuration > 0
    }

    private var isShowingPendingWorkflowNotification: Bool {
        DailyWorkflowPresentationPolicy.shouldShowPendingPrompt(
            hasPendingSession: dailyPlanningManager.isAwaitingPresentation,
            isNotchClosed: vm.notchState == .closed,
            isClosedOSDVisible: isShowingClosedNotchOSD,
            isPowerNotificationVisible: isShowingPowerNotification,
            isGreetingAnimationVisible: coordinator.helloAnimationRunning
        )
    }

    private var isShowingClosedNotchOSD: Bool {
        guard
            vm.notchState == .closed,
            coordinator.shouldShowSneakPeek(on: vm.screenUUID),
            systemIndicatorAllowed
        else {
            return false
        }

        let type = coordinator.sneakPeekState(for: vm.screenUUID).type
        return type != .music && type != .battery
    }

    private var isShowingPowerNotification: Bool {
        showsPowerNotice && vm.notchState == .closed
    }

    var body: some View {
        @Bindable var dropInteraction = vm.dropInteraction

        // Calculate scale based on gesture progress only
        let gestureScale: CGFloat = {
            guard gestureProgress != 0 else { return 1.0 }
            let scaleFactor = 1.0 + gestureProgress * 0.01
            return max(0.6, scaleFactor)
        }()

        let gesturesEnabled = Defaults[.enableGestures]
        let fallbackNoticeShown = shouldDisplayNowPlayingFallbackNotice

        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                let mainLayout = NotchLayout()
                    .frame(alignment: .top)
                    .padding(
                        .horizontal,
                        vm.notchState == .open ? openedInsets.top : closedHorizontalPadding
                    )
                    .padding([.horizontal, .bottom], vm.notchState == .open ? 12 : 0)
                    .background {
                        if NotchAvoidanceController.isSupported {
                            GeometryReader { proxy in
                                Color.clear
                                    .onAppear { recordClosedWidth(proxy.size.width) }
                                    .onChange(of: proxy.size.width) { _, width in recordClosedWidth(width) }
                                    .onChange(of: vm.notchState) { _, _ in recordClosedWidth(proxy.size.width) }
                            }
                        }
                    }
                    .background {
                        NotchSurfaceBackground(
                            shape: currentNotchShape,
                            finish: notchSurface,
                            glassLevel: glassLevel,
                            frostLevel: glassFrostLevel,
                            clearLevel: glassClearLevel,
                            tinted: tintedGlass
                        )
                        .opacity(shouldMakeNowPlayingTransparentForMenuBar ? 0.2 : 1.0)
                    }
                    .clipShape(revealing(currentNotchShape))
                          .overlay(alignment: .top) {
                              displayClosedNotchHeight.isZero && vm.notchState == .closed ? nil
                        : Rectangle()
                            .fill(.black.opacity(shouldMakeNowPlayingTransparentForMenuBar ? 0.2 : 1.0))
                            .frame(height: 1)
                            .padding(.horizontal, topCornerRadius)
                            .clipShape(revealing(Rectangle()))
                    }
                    .overlay {
                        if Defaults[.showMediaProgressBar] {
                            MediaProgressBar(
                                topCornerRadius: topCornerRadius,
                                bottomCornerRadius: currentBottomCornerRadius,
                                isVisible: isProgressBarVisible
                            )
                            .allowsHitTesting(false)
                            .opacity(isProgressBarVisible ? 1 : 0)
                            // Fade out quickly (before the notch expands), and
                            // fade back in only after the notch has settled.
                            .animation(
                                isProgressBarVisible
                                    ? .easeOut(duration: 0.2).delay(0.5)
                                    : .easeIn(duration: 0.12),
                                value: isProgressBarVisible
                            )
                        }
                    }
                    .overlay {
                        if showMuteIndicator && !isNotchHeightZero {
                            MuteIndicatorEdges(isNotchClosed: vm.notchState == .closed, shape: currentNotchShape)
                        }
                    }
                    .overlay {
                        if useCustomBorderColor {
                            let borderStyle = StrokeStyle(
                                lineWidth: CGFloat(notchBorderWidth),
                                lineCap: .round,
                                lineJoin: .round
                            )
                            // Non-notch displays (external monitors) have no physical camera cutout,
                            // so the upper shoulder curves should never appear regardless of state.
                            let screenHasNotch = vm.screenUUID
                                .flatMap { NSScreen.screen(withUUID: $0) }
                                .map { $0.safeAreaInsets.top > 0 } ?? false
                            let showUpperCurves = cornerRadiusScaling || (screenHasNotch && notchVisuallyClosedForCurves)
                            ZStack {
                                NotchBorderShape(
                                    topCornerRadius: topCornerRadius,
                                    bottomCornerRadius: currentBottomCornerRadius,
                                    topInset: showUpperCurves ? topCornerRadius : 0
                                )
                                .stroke(Color.effectiveBorder, style: borderStyle)

                                if showUpperCurves {
                                    NotchUpperCurvesShape(topCornerRadius: topCornerRadius)
                                        .stroke(Color.effectiveBorder, style: borderStyle)
                                }
                            }
                            // Offset the border 0.6pt outside the notch on every side.
                            .padding(-0.6)
                        }
                    }
                    .shadow(
                        color: ((vm.notchState == .open || isHovering) && Defaults[.enableShadow])
                            ? .black.opacity(0.7) : .clear, radius: 6
                    )
                    // Removed conditional bottom padding when using custom 0 notch to keep layout stable
                    .opacity((isNotchHeightZero && vm.notchState == .closed && !dailyPlanningManager.isAwaitingPresentation) ? 0.01 : 1)

                mainLayout
                    // alignment: .top matters here — without it this frame
                    // defaults to centering, and shrinking the height for a
                    // notification (openNotchHeight < vm.notchSize.height)
                    // then pulls the visible top edge down by half the
                    // difference instead of staying flush with the window's
                    // top-anchored origin. That's what read as "the notch
                    // sits a bit off the top of the screen."
                    // Use concrete closed/open heights so SwiftUI can interpolate
                    // the panel size. A nil-to-height frame jumps immediately.
                    .frame(
                        height: Defaults[.compactMode] && vm.notchState == .open
                            ? nil
                            : vm.notchState == .open
                                ? (openNotchHeight ?? vm.notchSize.height)
                                : (idleNotchYields ? yieldedIdleNotchHeight : displayClosedNotchHeight),
                        alignment: .top
                    )
                    .background(
                        GeometryReader { geometry in
                            let frame = geometry.frame(in: .global)
                            Color.clear
                                .onAppear { vm.onVisibleFrameChange?(frame) }
                                .onChange(of: frame) { _, newFrame in vm.onVisibleFrameChange?(newFrame) }
                        }
                    )
                    .conditionalModifier(true) { view in
                        return view
                            .animation(vm.notchState == .open ? StandardAnimations.open : StandardAnimations.close, value: vm.notchSize)
                            .animation(.smooth, value: gestureProgress)
                            .animation(.smooth, value: isNotchNarrow)
                            .animation(.smooth(duration: 0.2), value: revealedSide)
                            // Outermost on purpose: it only fires when the
                            // closed-state content changes (the key is stable
                            // across open/close), and when several keys change
                            // at once the innermost animation wins, so the
                            // open/close springs below keep precedence.
                            .animation(.smooth(duration: 0.3), value: closedNotchContent)
                    }
                    .overlay(alignment: .bottom) {
                        if showBarsVisualizer {
                            NotchBarsVisualizer()
                                // Stay within the flat bottom edge, not the rounded corners.
                                .padding(.horizontal, barsHorizontalInset)
                                // Top of the frame sits 1pt above the notch's bottom edge.
                                .offset(y: NotchBarsVisualizer.totalHeight - 1)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if showSecondActivityBubble, vm.notchState == .closed, !vm.hideOnClosed,
                           !coordinator.screenLocked, !displayClosedNotchHeight.isZero,
                           let item = SecondActivityBubble.item(in: liveActivities, selectedIndex: activityIndex) {
                            SecondActivityBubbleView(item: item, diameter: displayClosedNotchHeight)
                                .offset(x: displayClosedNotchHeight + 6)
                                .allowsHitTesting(false)
                                .transition(.scale(scale: 0.4).combined(with: .opacity))
                        }
                    }
                    .animation(.easeInOut(duration: 0.25), value: showBarsVisualizer)
                    .modifier(NotchBreathing(active: showBarsVisualizer && notchBreathing, shape: currentNotchShape))
                    .contentShape(revealing(Rectangle()))
                    .allowsHitTesting(!shouldMakeNowPlayingTransparentForMenuBar)
                    .onHover { hovering in
                        handleHover(hovering)
                    }
                    .onTapGesture {
                        if vm.notchState == .closed && !shouldDisplayNowPlayingFallbackNotice {
                            doOpen()
                        }
                    }
                    .conditionalModifier(gesturesEnabled && !fallbackNoticeShown) { view in
                        view
                            .panGesture(direction: .down, enabled: !isExtensionTabVisible && !isHoveringTabs) { translation, phase in
                                handleDownGesture(translation: translation, phase: phase)
                            }
                    }
                    .conditionalModifier(Defaults[.closeGestureEnabled] && gesturesEnabled && !fallbackNoticeShown) { view in
                        view
                            .panGesture(direction: .up, enabled: !isExtensionTabVisible && !isHoveringTabs) { translation, phase in
                                handleUpGesture(translation: translation, phase: phase)
                            }
                    }
                    .conditionalModifier(Defaults[.enableHorizontalMediaGestures] && gesturesEnabled && !fallbackNoticeShown) { view in
                        view
                            .panGesture(direction: .left, enabled: !isExtensionTabVisible && !isHoveringTabs) { translation, phase in
                                handleNextTrackGesture(translation: translation, phase: phase)
                            }
                            .panGesture(direction: .right, enabled: !isExtensionTabVisible && !isHoveringTabs) { translation, phase in
                                handlePreviousTrackGesture(translation: translation, phase: phase)
                            }
                    }
                    .allowsHitTesting(!coordinator.screenLocked)   // lock screen: fully non-interactive
                    .onChange(of: coordinator.screenLocked) { _, locked in
                        // If the notch was open the instant the screen locked, snap it shut.
                        if locked && vm.notchState == .open {
                            withAnimation(animationSpring) { vm.close() }
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .sharingDidFinish)) { _ in
                        scheduleCloseIfNotHovering(overNotch: vm)
                    }
                    .onChange(of: vm.notchState) { _, state in
                        if state == .open {
                            FloatingDropTargetController.shared.notchDidOpen()
                            notchVisuallyClosedForCurves = false
                        } else {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                if vm.notchState == .closed {
                                    notchVisuallyClosedForCurves = true
                                }
                            }
                        }
                    }
                    // A new notification always takes the front of the stack,
                    // even if the user had swiped away to music.
                    .onChange(of: notificationManager.activeNotification?.id) { _, newID in
                        if newID != nil { activityIndex = 0 }
                        handleNotificationAutoExpand(newID: newID)
                    }
                    // A starting eye break comes to the front of the stack.
                    .onChange(of: eyeBreakReminder.banner != nil) { _, hasBreak in
                        guard hasBreak,
                              let index = liveActivities.firstIndex(where: { if case .eyeBreak = $0 { true } else { false } })
                        else { return }
                        activityIndex = index
                    }
                    // A timer that just ended comes to the front of the stack.
                    .onChange(of: timerCenter.endCard?.id) { _, id in
                        guard let id,
                              let index = liveActivities.firstIndex(where: { if case .countdown(id) = $0 { true } else { false } })
                        else { return }
                        activityIndex = index
                    }
                    // Activities disappear on their own (a notification
                    // expires, music stops). Keep the selection in range so
                    // the stack falls back to whatever is left instead of
                    // pointing past the end.
                    .onChange(of: liveActivities.count) { _, count in
                        if activityIndex >= count { activityIndex = max(count - 1, 0) }
                    }
                    .onChange(of: vm.isPopoverActive) { _, _ in
                        guard !vm.isDismissingPopoverForPlayback else { return }
                        scheduleCloseIfNotHovering(overNotch: vm)
                    }
                    .onReceive(extensionTabInput?.interactionChanges.eraseToAnyPublisher()
                               ?? Empty<Void, Never>().eraseToAnyPublisher()) { _ in
                        scheduleCloseIfNotHovering(overNotch: vm)
                    }
                    .sensoryFeedback(hapticStrength.sensoryFeedback, trigger: haptics)
                    .contextMenu {
                        Button("Settings") {
                            DispatchQueue.main.async {
                                SettingsWindowController.shared.showWindow()
                            }
                        }
                        .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
                        Button("Edit Widgets") {
                            DispatchQueue.main.async {
                                _ = vm.open()
                                WidgetGridModel.shared.beginEditing()
                            }
                        }
                        Divider()
                        Menu("Face mood") {
                            ForEach(Mood.allCases, id: \.self) { mood in
                                Button(mood.rawValue.capitalized) {
                                    Defaults[.selectedMood] = mood
                                }
                            }
                        }
                        Divider()
                        Button("Quit Notchyard") {
                            NSApplication.shared.terminate(nil)
                        }
                    }
                if showsFloatingTabs {
                    // Hovering the detached strip counts as hovering the notch,
                    // so moving down to switch tabs never closes it.
                    TabSelectionView(presentation: .floating(maximumWidth: NotchWorkspaceLayout.compactContentWidth))
                        .shadow(color: Defaults[.enableShadow] ? .black.opacity(0.45) : .clear, radius: 6, y: 2)
                        .onHover { hovering in
                            isHoveringTabs = hovering
                            handleHover(hovering)
                        }
                        .onDisappear { isHoveringTabs = false }
                        .padding(.top, NotchTabStripMetrics.floatingGap)
                        .transition(.opacity)
                }
                if vm.chinHeight > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.01))
                        .frame(width: computedChinWidth, height: vm.chinHeight)
                }
            }
            .animation(StandardAnimations.open, value: isShowingPendingWorkflowNotification)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: showsFloatingTabs)
        }
        .padding(.bottom, 8)
        .frame(
            width: max(windowSize.width, vm.notchSize.width),
            height: max(windowSize.height, vm.notchSize.height + floatingTabStripReservation + shadowPadding),
            alignment: .top
        )
        .ignoresSafeArea(.all)
        .conditionalModifier(notchSurface == .black) { view in
            // The glass must sample the desktop backdrop instead of a flattened offscreen layer.
            view.compositingGroup()
        }
        .scaleEffect(
            x: gestureScale,
            y: gestureScale,
            anchor: .top
        )
        .animation(.smooth, value: gestureProgress)
        .background(alignment: .top) { dragDetector }
        .preferredColorScheme(.dark)
        .environmentObject(vm)
        .environment(\.notchUsesGlass, notchSurface != .black)
        .onChange(of: showsFullscreenAllowedContent, initial: true) { _, shows in
            if vm.showsFullscreenAllowedContent != shows {
                vm.showsFullscreenAllowedContent = shows
            }
        }
        .onChange(of: vm.notchState) { _, state in
            // Stats are sampled only while the notch is open, whichever tab
            // is showing, so the Stats tab is already up to date when picked.
            if state == .open {
                SystemStatsManager.shared.beginObserving()
            } else {
                SystemStatsManager.shared.endObserving()
            }
        }
        .onChange(of: pdfSummaryState.isPresented) { _, _ in
            // The PDF summary replaces the shelf at a taller size.
            if vm.notchState == .open {
                withAnimation(animationSpring) {
                    vm.notchSize = notchOpenSize(for: coordinator.tabSelection)
                }
            }
        }
        .onChange(of: agentsManager.requests.count) { old, new in
            // A new question or permission request comes to the front of the stack.
            if new > old { activityIndex = 0 }
        }
        .onChange(of: dropInteraction.anyDropZoneTargeting) { _, isTargeted in
            anyDropDebounceTask?.cancel()

            if isTargeted {
                showShelfForDrag()
                return
            }

            anyDropDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(dropEventAcknowledgementDelayMilliseconds))
                guard !Task.isCancelled else { return }

                if dropInteraction.dropEvent {
                    dropInteraction.dropEvent = false
                    return
                }

                dropInteraction.dropEvent = false
                if !isExtensionTabVisible && !SharingStateManager.shared.preventNotchClose {
                    vm.close()
                }
            }
        }
    }

    @ViewBuilder
    func NotchLayout() -> some View {
        @Bindable var dropInteraction = vm.dropInteraction
        let sneakPeekType = coordinator.sneakPeekState(for: vm.screenUUID).type
        let sneakPeekShowing = coordinator.shouldShowSneakPeek(on: vm.screenUUID)
            && (sneakPeekType == .music || systemIndicatorAllowed)
        let sneakPeekBinding = coordinator.binding(for: vm.screenUUID)
        let inlineOSD = effectiveInlineOSD(
            Defaults[.inlineOSD], hasNotch: vm.hasNotch, keptInMenuBar: peekKeptInMenuBar)
        let activities = liveActivities

        VStack(alignment: .leading) {
            VStack(alignment: .leading) {
                if coordinator.helloAnimationRunning {
                    Spacer()
                    HelloAnimation(onFinish: {
                        vm.closeHello()
                    }).frame(
                        width: getClosedNotchSize().width,
                        height: 80
                    )
                    .padding(.top, 40)
                    Spacer()
                } else if coordinator.screenLocked && !coordinator.unlockAnimationRunning {
                    // Locked: only the padlock (left) + the non-private soundwave (right, when
                    // playing). No album art / title / calendar / shelf, and non-interactive.
                    lockedNotchContent(morphing: false)
                } else if coordinator.unlockAnimationRunning {
                    // The padlock morphs open in place; the soundwave continues; then back to normal.
                    lockedNotchContent(morphing: true)
                } else {
                    if shouldDisplayNowPlayingFallbackNotice,
                       let notice = musicManager.nowPlayingNotice {
                        nowPlayingFallbackNotice(notice)
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                    } else if showsPowerNotice && vm.notchState == .closed {
                        PowerStatusNotice(notchWidth: vm.closedNotchSize.width, height: displayClosedNotchHeight)
                    } else if coordinator.expandingView.type == .network && coordinator.expandingView.show
                        && vm.notchState == .closed
                    {
                        BoringNetworkActivityView(
                            statusText: networkModel.statusText,
                            symbolName: networkModel.symbolName,
                            isConnected: networkModel.isConnected,
                            textWidth: networkModel.textWidth,
                            centerWidth: vm.closedNotchSize.width + 10
                        )
                        .frame(height: displayClosedNotchHeight, alignment: .center)
                        } else if showBluetoothActivity {
                            BluetoothAccessoryView()
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        } else if sneakPeekShowing && inlineOSD && (sneakPeekType != .music) && (sneakPeekType != .battery) && vm.notchState == .closed {
                           InlineOSD(
                              type: sneakPeekBinding.type,
                              value: sneakPeekBinding.value,
                              icon: sneakPeekBinding.icon,
                              accent: sneakPeekBinding.accent,
                              hoverAnimation: $isHovering,
                              gestureProgress: $gestureProgress
                          )
                              .transition(.opacity)
                      } else if let session = dailyPlanningManager.pendingSession,
                                isShowingPendingWorkflowNotification {
                          DailyWorkflowNotificationView(
                              session: session,
                              notchWidth: vm.hasNotch ? vm.closedNotchSize.width + 10 : 0,
                              height: max(32, displayClosedNotchHeight)
                          )
                          .transition(.opacity)
                      } else if capsLockManager.isOn && Defaults[.showCapsLockIndicator] && vm.notchState == .closed && !coordinator.shouldShowSneakPeek(on: vm.screenUUID) && !vm.fullscreenHiding {
                          CapsLockIndicatorView()
                              .transition(.opacity)
                      } else if !activities.isEmpty && vm.notchState == .closed && !vm.hideOnClosed && !isNotchNarrow {
                          LiveActivityStack(items: activities, index: $activityIndex) { item in
                              switch item {
                              case .notification(let notification):
                                  NotificationLiveActivity(notification: notification)
                              case .meeting(let meeting):
                                  MeetingLiveActivity(alert: meeting)
                              case .eyeBreak(let eyeBreak):
                                  EyeBreakLiveActivity(banner: eyeBreak)
                              case .microphone:
                                  MicrophoneLiveActivity()
                              case .agents:
                                  AgentsLiveActivity()
                              case .music:
                                  MusicLiveActivity()
                                      .frame(alignment: .center)
                                      .opacity(shouldMakeNowPlayingTransparentForMenuBar ? 0.18 : 1.0)
                                      .closedNotchLyrics(isBelowNotch: $hasLyricsBelowNotch)
                              case .pomodoro:
                                  PomodoroLiveActivity()
                              case .countdown(let id):
                                  CountdownLiveActivity(id: id)
                              case .keepAwake:
                                  CaffeineLiveActivity()
                              case .extensionActivity(let id):
                                  if let activity = activityCenter.activity(for: id) {
                                      extensionActivityView(activity)
                                  }
                              }
                          }
                      } else if showsRecordingActivity && !vm.hideOnClosed {
                          RecordingLiveActivity()
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && (!musicManager.isPlaying && musicManager.isPlayerIdle) && Defaults[.showNotHumanFace] && !vm.fullscreenHiding && !isNotchNarrow && !idleNotchYields {
                          BoringFaceAnimation()
                       } else if showsHeader {
                           // No tab bar over a notification: it's a glance,
                           // not a place to switch between home and shelf —
                           // and the header spans the full notch width,
                           // which is what was stretching the whole panel
                           // out around a short message.
                           if dailyPlanningManager.isPresenting || dailyPlanningManager.isFinishingSession {
                               Color.clear
                                   .frame(height: max(38, displayClosedNotchHeight))
                           } else {
                               BoringHeader(albumArtNamespace: albumArtNamespace, showsTabs: !usesFloatingTabs)
                                   .frame(height: max(38, displayClosedNotchHeight))
                                   .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
                           }
                       }
                        // New case to enable compact notch on external displays
                        else if !vm.hasNotch {
                           // Compact mode also lands here while open, so the
                           // clock is limited to the closed, visible notch.
                           if idleNotchYields {
                               Rectangle().fill(.clear).frame(
                                   width: vm.closedNotchSize.width - 20,
                                   height: yieldedIdleNotchHeight)
                           } else if showClockWithoutNotch && vm.notchState == .closed && !isNotchHeightZero {
                               NotchClockView()
                                   .frame(width: vm.closedNotchSize.width - 20, height: displayClosedNotchHeight)
                           } else {
                               Rectangle().fill(.clear).frame(
                                   width: vm.closedNotchSize.width - 20,
                                   height: idleNonNotchHeight(
                                       closedHeight: displayClosedNotchHeight,
                                       usesFullHeight: fullHeightIdleNotch))
                           }
                       } else {
                           Rectangle().fill(.clear).frame(width: emptyNotchWidth, height: displayClosedNotchHeight)
                       }

                        if sneakPeekShowing && !coordinator.screenLocked {
                           if (sneakPeekType != .music) && (sneakPeekType != .battery) && !inlineOSD && vm.notchState == .closed {
                              SystemEventIndicatorModifier(
                                  eventType: sneakPeekBinding.type,
                                  value: sneakPeekBinding.value,
                                  icon: sneakPeekBinding.icon,
                                  accent: sneakPeekBinding.accent,
                                  sendEventBack: { newVal in
                                      switch coordinator.sneakPeekState(for: vm.screenUUID).type {
                                      case .volume:
                                          VolumeManager.shared.setAbsolute(Float32(newVal))
                                      case .brightness:
                                          BrightnessManager.shared.setAbsolute(value: Float32(newVal))
                                      default:
                                          break
                                      }
                                  }
                              )
                              .padding(.bottom, 10)
                              .padding(.leading, 4)
                              .padding(.trailing, 8)
                          }
                           // Old sneak peek music
                           else if coordinator.sneakPeekState(for: vm.screenUUID).type == .music {
                               if vm.notchState == .closed && !musicHiddenByFullscreen && !shouldHideNowPlayingForMenuBar && screenSneakPeekStyle == .standard {
                                   standardMusicPeek()
                                       .opacity(shouldMakeNowPlayingTransparentForMenuBar ? 0.18 : 1.0)
                               }
                           }
                       } else if showingPersistentStandardPeek && !shouldHideNowPlayingForMenuBar {
                           standardMusicPeek()
                               .opacity(shouldMakeNowPlayingTransparentForMenuBar ? 0.18 : 1.0)
                       }
                        }
                      }
                      .conditionalModifier(showingStandardPeekLine) { view in
                          view
                              .fixedSize()
                      }
                      .zIndex(1)
            if vm.notchState == .open && !coordinator.screenLocked {
                VStack {
                    // An open notch with a live notification is showing the
                    // reply UI — the usual tabs can wait until it's dismissed.
                    if dailyPlanningManager.isPresenting || dailyPlanningManager.isFinishingSession {
                        DailyPlanningView()
                    } else if let notification = notificationManager.activeNotification {
                        NotificationExpandedView(notification: notification)
                            .id(notification.id)
                    } else if let meeting = meetingManager.alert {
                        MeetingExpandedView(alert: meeting)
                            .id(meeting.eventID)
                    } else if let eyeBreak = eyeBreakReminder.banner {
                        EyeBreakExpandedView(banner: eyeBreak)
                    } else if let timer = timerEndCard {
                        TimerEndCardView(timer: timer)
                            .id(timer.id)
                    } else if let downloads = finishedDownloadCard {
                        DownloadFinishedCard(downloads: downloads)
                    } else if isExtensionTabVisible, let id = coordinator.selectedExtensionTabID {
                        ExtensionTabContent(id: id, displayID: activityContext.displayID, presentation: tabPresentation)
                            .frame(width: workspaceLayout.contentWidth, height: workspaceLayout.contentHeight)
                            .clipped()
                    } else if pdfSummaryState.isPresented && coordinator.currentView == .shelf {
                        AppleIntelligencePDFSummaryOverlay()
                            .padding(.horizontal, 8)
                            .padding(.bottom, 12)
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    } else if compactMode && coordinator.currentView == .shelf {
                        // The shelf (picked from the floating tabs or opened by
                        // a file drag) in the compact workspace's bounds.
                        ShelfView(dropInteraction: vm.dropInteraction, animation: vm.animation, compact: true)
                            .frame(width: workspaceLayout.contentWidth, height: workspaceLayout.contentHeight)
                            .clipped()
                    } else if compactMode {
                        // The compact workspace only has the player, the shelf
                        // and compact extension tabs; any other built-in tab
                        // shows the player.
                        // 336 = Atoll's 420 base less 20%, which also lands
                        // within a few points of their Dynamic Island width
                        // (340) — the tighter of their two compact sizes.
                        CompactHomeView(
                            albumArtNamespace: albumArtNamespace,
                            horizontalMediaGestureFeedback: horizontalMediaGestureFeedback
                        )
                        .frame(width: 336)
                        .onHover { hovering in
                            isHoveringMusicArea = hovering
                        }
                        .onDisappear {
                            isHoveringMusicArea = false
                        }
                    } else {
                        ZStack {
                        Group {
                        switch coordinator.currentView {
                        case .music:
                            NotchHomeView(
                                albumArtNamespace: albumArtNamespace,
                                horizontalMediaGestureFeedback: horizontalMediaGestureFeedback,
                                isHoveringMusicArea: $isHoveringMusicArea
                            )
                        case .calendar:
                            NotchCalendarView()
                        case .shelf:
                            ShelfView(
                                dropInteraction: vm.dropInteraction,
                                animation: vm.animation
                            )
                        case .clipboard:
                            ClipboardView()
                        case .notes:
                            NotchNotesView()
                        case .dailyPlanning:
                            DailyPlanningView()
                        case .todos:
                            TodoView()
                        case .weather:
                            WeatherView()
                                .environmentObject(vm)
                        case .stats:
                            SystemStatsView()
                        case .screenTime:
                            ScreenTimeView()
                        case .timer:
                            if Defaults[.enablePomodoro] {
                                PomodoroView()
                            } else {
                                NotchHomeView(
                                    albumArtNamespace: albumArtNamespace,
                                    horizontalMediaGestureFeedback: horizontalMediaGestureFeedback,
                                    isHoveringMusicArea: $isHoveringMusicArea
                                )
                            }
                        case .capture:
                            CaptureView()
                        case .battery:
                            BatteryInfoPageView()
                        case .bibleVerse:
                            BibleVersePanelView()
                        case .dock:
                            DockView()
                        case .display:
                            DisplayBrightnessView()
                        case .notifications:
                            NotificationHistoryView()
                        case .camera:
                            CameraTabView()
                        case .time:
                            NotchTimeView()
                        case .date:
                            NotchDateView()
                        case .widgets:
                            WidgetGridView()
                        case .quickNotes:
                            QuickNotesView()
                        case .timers:
                            TimersView()
                        case .scripts:
                            ScriptsView()
                        case .agents:
                            AgentsWorkspaceView()
                        case .terminal:
                            TerminalWorkspaceView()
                        case .shortcuts:
                            ShortcutsWorkspaceView()
                        }
                        }
                        // One identity per tab, so a tab change is a removal plus an insertion
                        // that picks up the transition (a cross-fade unless tab swipes are on).
                        .id(coordinator.currentView)
                        .transition(tabSlideEnabled ? tabSlide : .opacity)
                    }
                        .background {
                            if tabSlideEnabled {
                                TabSwipeMonitor(
                                    yieldsToMediaGestures: Defaults[.enableHorizontalMediaGestures]
                                        && isHorizontalMediaGestureContext
                                )
                            }
                        }
                    }
                }
                .transition(
                    dailyPlanningManager.isPresenting || dailyPlanningManager.isAwaitingPresentation
                        || dailyPlanningManager.isFinishingSession
                        ? .opacity
                        : .scale(scale: 0.8, anchor: .top)
                            .combined(with: .opacity)
                            .animation(.smooth(duration: 0.35))
                )
                .zIndex(1)
                .allowsHitTesting(vm.notchState == .open)
                .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
            }
        }
        .onDrop(
            of: isExtensionTabVisible ? [] : ShelfDropService.supportedContentTypes,
            delegate: GeneralDropTargetDelegate(
                isTargeted: $dropInteraction.generalDropTargeting,
                acceptsDrop: dropLandsOnShelf,
                onDrop: loadIntoShelf
            )
        )
    }

    private func nowPlayingFallbackNotice(_ notice: NowPlayingFallbackNotice) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.orange)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)

                Text(notice.subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.62))
            }
            .lineLimit(2)

            Spacer(minLength: 5)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(width: nowPlayingFallbackNoticeWidth)
        .frame(minHeight: 58)
        .accessibilityElement(children: .combine)
        .onAppear {
            if musicManager.markNowPlayingNoticePresented(notice.id) {
                announceNowPlayingFallbackNotice(notice)
            }
        }
    }

    private func announceNowPlayingFallbackNotice(_ notice: NowPlayingFallbackNotice) {
        let announcement = "\(String(localized: notice.title)). \(String(localized: notice.subtitle))."
        NSAccessibility.post(
            element: NSApplication.shared,
            notification: .announcementRequested,
            userInfo: [
                .announcement: announcement,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    /// Locked notch: the padlock sits in the LEFT chin (where album art would be — but the
    /// art/title are private, so the lock replaces them); the non-private audio soundwave
    /// stays in the RIGHT chin while music plays. The notch widens horizontally just enough.
    @ViewBuilder
    private func lockedNotchContent(morphing: Bool) -> some View {
        let musicPlaying = musicManager.isPlaying || !musicManager.isPlayerIdle
        HStack(spacing: 0) {
            Group {
                if morphing {
                    UnlockAnimation(immediate: true, onFinish: {
                        withAnimation(.smooth(duration: 0.4)) {
                            coordinator.unlockAnimationRunning = false
                        }
                    })
                } else {
                    UnlockAnimation(autoPlay: false)
                }
            }
            .frame(width: 30)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width + 20)   // physical-notch gap

            if musicPlaying {
                // Abstract soundwave only — reveals nothing about the track.
                MusicVisualizer(
                    isPlaying: musicManager.isPlaying,
                    tintColor: Defaults[.coloredSpectrogram]
                        ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.5)
                        : Color.gray
                )
                .frame(width: 18, height: 12)
                .frame(width: 30)
            }
        }
        .frame(height: displayClosedNotchHeight, alignment: .center)
    }

    /// An extension's closed-notch activity, laid out around the camera by the
    /// shared host. Its measured width sizes the chin.
    private func extensionActivityView(_ activity: AnyNotchLiveActivity) -> some View {
        let maximumWidth = windowSize.width - 2 * cornerRadiusInsets.closed.bottom
        let viewContext = LiveActivityViewContext(
            displayID: activityContext.displayID,
            height: displayClosedNotchHeight,
            maximumSideWidth: max(0, (maximumWidth - vm.closedNotchSize.width - 2 * liveActivityEdgeMargin) / 2),
            isHovered: isHovering,
            gestureProgress: gestureProgress
        )
        return NotchActivityHost(
            contentID: activity.descriptor.id,
            safeAreaWidth: vm.closedNotchSize.width,
            height: viewContext.height,
            maximumWidth: maximumWidth,
            clearance: liveActivityEdgeMargin,
            onWidthChange: { extensionActivityWidth = $0 }
        ) {
            activity.leading(context: viewContext)
        } trailing: {
            activity.trailing(context: viewContext)
        }
    }

    @ViewBuilder
    func BoringFaceAnimation() -> some View {
        HStack {
            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width + 20)
            let faceScale = min(1.0, displayClosedNotchHeight / 30.0)
            AnimatedFace(height: 24.0 * faceScale, width: 30.0 * faceScale)
        }.frame(
            height: displayClosedNotchHeight,
            alignment: .center
        )
    }

    /// True while the song-change peek is expanding the closed pill inline.
    private var showingInlineMusicPeek: Bool {
        guard screenSneakPeekStyle == .inline else { return false }
        return (coordinator.expandingView.show && coordinator.expandingView.type == .music)
            || showingPersistentMusicPeek
    }

    /// Width of the black centre section of the closed music pill.
    ///
    /// Derived from the real notch width rather than the previous hard-coded
    /// 380. That constant assumed a particular notch size: the title sits
    /// left of the cutout and the artist right of it, separated by a spacer
    /// as wide as the notch itself, so on a wider notch there was no room
    /// left for the artist and the labels collided. Sizing from
    /// closedNotchSize keeps a fixed label budget either side whatever the
    /// hardware is, and keeps the inner margin in play so content
    /// clears the bezel — the inline path had dropped it entirely.
    private var musicActivityCenterWidth: CGFloat {
        let margin = vm.closedNotchSize.width - 4 + (2 * musicMargin.inner)
        guard showingInlineMusicPeek else { return margin }
        return margin + (2 * inlineMusicPeekLabelWidth)
    }

    /// Space reserved for the title (left of the cutout) and artist (right).
    private let inlineMusicPeekLabelWidth: CGFloat = 110

    @ViewBuilder
    func CaffeineLiveActivity() -> some View {
        HStack {
            // Left: filled cup in accent — primary glanceable indicator
            Image(systemName: "cup.and.heat.waves.fill")
                .foregroundColor(Color.effectiveAccent)
                .imageScale(.medium)
                .frame(
                    width: max(0, vm.effectiveClosedNotchHeight - 12),
                    height: max(0, vm.effectiveClosedNotchHeight - 12),
                    alignment: .center
                )

            // Middle: black notch silhouette
            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - cornerRadiusInsets.closed.top)

            // Right: small accent dot
            Circle()
                .fill(Color.effectiveAccent)
                .frame(width: 10, height: 10)
                .frame(
                    width: max(0, vm.effectiveClosedNotchHeight - 12),
                    height: max(0, vm.effectiveClosedNotchHeight - 12)
                )
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
    }

    @ViewBuilder
    func MusicLiveActivity() -> some View {
        let notchHeight = displayClosedNotchHeight
        let radiusScale = cornerRadiusScaleFactor
        let coloredSpectrogram = Defaults[.coloredSpectrogram]
        let inlineSneakPeekStyle = screenSneakPeekStyle == .inline

        HStack(spacing: 0) {
            // Closed-mode album art: scale padding and corner radius according to cornerRadiusScaleFactor
            let baseArtSize = notchHeight - 12
            let scaledArtSize: CGFloat = {
                if let scale = radiusScale {
                    return notchHeight - 12 * scale
                }
                return baseArtSize
            }()
            // The art's top/bottom gap to the pill; the leading offset below
            // trims the row's edge slack down to this same inset.
            let artVerticalInset = (notchHeight - scaledArtSize) / 2

            let closedCornerRadius: CGFloat = {
                let base = MusicPlayerImageSizes.cornerRadiusInset.closed
                if let scale = radiusScale {
                    return max(0, base * scale)
                }
                return base
            }()

            currentAlbumArtImage
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: closedCornerRadius)
                )
                .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
                .frame(
                    width: scaledArtSize,
                    height: scaledArtSize
                )
                // Only ever outwards: the center section would cover the art's inner edge.
                .offset(x: min(0, artVerticalInset - (musicMargin.outer - cornerRadiusInsets.closed.top)))
                .opacity(albumArtDisplayMode == .fade ? albumArtOpacity : 1.0)
                .conditionalModifier(closedNotchQuickControls) { view in
                    view
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            isOverQuickControl = hovering
                            if hovering { showSongFromQuickControl() }
                        }
                }

            Rectangle()
                .fill(.black)
                .overlay(
                    // .center, not .top: the album art beside this is
                    // vertically centered, so top-aligned labels sat visibly
                    // high against it.
                    HStack(alignment: .center) {
                        if showingInlineMusicPeek {
                            MarqueeText(
                                musicManager.songTitle,
                                color: coloredSpectrogram
                                    ? Color(nsColor: musicManager.avgColor) : Color.gray,
                                delayDuration: 0.4,
                                frameWidth: inlineMusicPeekLabelWidth,
                                loops: !showingPersistentMusicPeek
                            )
                            Spacer(minLength: vm.closedNotchSize.width)
                            // Song Artist
                            Text(musicManager.artistName)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: inlineMusicPeekLabelWidth, alignment: .trailing)
                                .foregroundStyle(
                                    coloredSpectrogram
                                        ? Color(nsColor: musicManager.avgColor)
                                        : Color.gray
                                )
                        }
                    }
                    .padding(.horizontal, 8)
                )
                .overlay {
                    // Without a hardware notch this middle part is visible
                    // instead of hidden behind the cutout, so the clock
                    // stays here while music plays. The inline peek labels
                    // sit outside the notch width and leave it free.
                    if showClockWithoutNotch && !vm.hasNotch {
                        NotchClockView()
                    }
                }
                .frame(width: musicActivityCenterWidth)

            HStack {
                MusicVisualizer(
                    isPlaying: musicManager.isPlaying,
                    tintColor: coloredSpectrogram
                    ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.5)
                    : Color.gray
                )
                // As tall as the album art opposite, so the bars shrink with
                // it on small notch heights instead of being cropped.
                .frame(width: 18, height: max(0, scaledArtSize))
                .matchedGeometryEffect(id: "spectrum", in: albumArtNamespace)
            }
            .conditionalModifier(closedNotchQuickControls) { view in
                view
                    .contentShape(Rectangle())
                    .onHover { isOverQuickControl = $0 }
                    .onTapGesture { musicManager.togglePlay() }
                    .help(musicManager.isPlaying ? Text("Pause") : Text("Play"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(musicManager.isPlaying ? Text("Pause") : Text("Play"))
            }
            .frame(
                width: max(
                    0,
                    notchHeight - 12
                        + gestureProgress / 2
                ),
                height: max(
                    0,
                    notchHeight - 12
                ),
                alignment: .center
            )
        }
        .frame(
            height: notchHeight,
            alignment: .center
        )
        // The closed notch already adds its own horizontal padding around every activity.
        .padding(.horizontal, musicMargin.outer - cornerRadiusInsets.closed.bottom)
        .onAppear {
            refreshAlbumArtFade()
        }
        .onChange(of: musicManager.songTitle) { _, _ in
            refreshAlbumArtFade()
        }
        .onChange(of: vm.notchState) { _, _ in
            refreshAlbumArtFade()
        }
        .onChange(of: isHovering) { _, _ in
            refreshAlbumArtFade()
        }
        .onChange(of: albumArtDisplayMode) { _, _ in
            refreshAlbumArtFade()
        }
        .onDisappear { isOverQuickControl = false }
    }

    /// Hovering the closed notch's artwork shows the song, as a song change does.
    private func showSongFromQuickControl() {
        guard !musicManager.songTitle.isEmpty else { return }
        let duration = Defaults[.sneakPeekDuration]
        quickControlHoldUntil = Date().addingTimeInterval(ClosedNotchQuickControls.holdDuration(peekDuration: duration))
        if screenSneakPeekStyle == .inline {
            coordinator.toggleExpandingView(status: true, type: .music)
        } else {
            coordinator.toggleSneakPeek(status: true, type: .music, duration: duration, targetScreenUUID: vm.screenUUID)
        }
    }

    private var currentAlbumArtImage: Image {
        if albumArtDisplayMode == .appIcon,
           let bundleID = musicManager.bundleIdentifier,
           !bundleID.isEmpty {
            return appIcon(for: bundleID)
        }
        return Image(nsImage: musicManager.albumArt)
    }

    private func refreshAlbumArtFade() {
        guard albumArtDisplayMode == .fade else {
            albumArtFadeTask?.cancel()
            albumArtFadeTask = nil
            if albumArtOpacity != 1.0 {
                withAnimation(.easeInOut(duration: 0.3)) {
                    albumArtOpacity = 1.0
                }
            }
            return
        }

        if vm.notchState != .closed || isHovering {
            albumArtFadeTask?.cancel()
            albumArtFadeTask = nil
            withAnimation(.easeInOut(duration: 0.3)) {
                albumArtOpacity = 1.0
            }
            return
        }

        scheduleAlbumArtFade()
    }

    private func scheduleAlbumArtFade() {
        albumArtFadeTask?.cancel()
        withAnimation(.easeInOut(duration: 0.3)) {
            albumArtOpacity = 1.0
        }
        albumArtFadeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
            withAnimation(.easeInOut(duration: 1.0)) {
                albumArtOpacity = 0.0
            }
        }
    }

    @ViewBuilder
    var dragDetector: some View {
        @Bindable var dropInteraction = vm.dropInteraction

        if Defaults[.boringShelf] && vm.notchState == .closed && !shouldDisplayNowPlayingFallbackNotice && !coordinator.screenLocked {
            // The window also reserves room for a detached tab strip; a drag
            // passing below the notch area must not open the shelf.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: max(0, windowSize.height - floatingTabStripReservation))
                .contentShape(Rectangle())
        .onDrop(of: ShelfDropService.supportedContentTypes, isTargeted: $dropInteraction.dragDetectorTargeting) { providers in
            loadIntoShelf(providers)
            return true
        }
        } else {
            EmptyView()
        }
    }

}
// MARK: - Gesture & Hover Handling

extension ContentView {
    @discardableResult
    private func doOpen() -> Bool {
        guard !coordinator.screenLocked else { return false }
        var didOpen = false
        withAnimation(StandardAnimations.open) {
            didOpen = vm.open()
        }
        return didOpen
    }

    /// A drag over the notch brings up the Shelf, opening the notch if it is closed. An open
    /// notch on another tab, or compact mode's player, has no drop target of its own, so a
    /// drag from another app switches it to the Shelf too. A drag that started inside the
    /// notch (text out of a note, say) leaves the tab alone.
    private func showShelfForDrag() {
        guard Defaults[.boringShelf] else { return }
        if vm.notchState == .closed {
            guard doOpen() else { return }
        } else {
            guard DragSession.shared.isContentDragging else { return }
        }
        coordinator.currentView = .shelf
        vm.shelfOpenedByDrag = true
    }

    /// Whether a drop on the notch outside the Shelf's own tiles (the header, the gaps
    /// between tiles) lands on the Shelf. The notch is usually just opening under the pointer
    /// when the drop happens there. A closed notch opens on the Shelf; an open one has to be
    /// showing it (the open-content branches in NotchLayout).
    private var dropLandsOnShelf: Bool {
        guard Defaults[.boringShelf], !coordinator.screenLocked else { return false }
        guard vm.notchState == .open else { return !shouldDisplayNowPlayingFallbackNotice }
        return coordinator.currentView == .shelf
            && !dailyPlanningManager.isPresenting
            && !dailyPlanningManager.isFinishingSession
            && notificationManager.activeNotification == nil
            && meetingManager.alert == nil
            && eyeBreakReminder.banner == nil
            && timerEndCard == nil
            && !pdfSummaryState.isPresented
            && (!Defaults[.compactMode] || vm.shelfOpenedByDrag)
    }

    private func loadIntoShelf(_ providers: [NSItemProvider]) {
        vm.dropInteraction.dropEvent = true
        ShelfStateViewModel.shared.load(providers)
    }

    /// With notificationAutoExpand on, a new notification opens a closed notch
    /// so it can be read at a glance. When the notification is gone (expired
    /// or dismissed) the notch closes again, but only if it opened on its own
    /// and the pointer is not on it; otherwise the hover handler owns closing.
    private func handleNotificationAutoExpand(newID: String?) {
        guard newID != nil else {
            guard isNotificationAutoOpened else { return }
            isNotificationAutoOpened = false
            if vm.notchState == .open, !isHovering, !vm.isPopoverActive {
                vm.close()
            }
            return
        }

        guard Defaults[.notificationAutoExpand],
              vm.notchState == .closed,
              !vm.hideOnClosed,
              !isHovering else { return }

        notificationManager.beginAutoPresentation()
        isNotificationAutoOpened = doOpen()
    }

    // MARK: - Hover Management

    /// Closes the open notch after the hover grace period unless a popover
    /// still owns the pointer.
    private func scheduleCloseIfNotHovering(overNotch notchViewModel: BoringViewModel) {
        guard notchViewModel.notchState == .open,
              !isHovering,
              !notchViewModel.isPopoverActive,
              extensionTabInput?.keepsNotchOpen != true else { return }
        hoverTask?.cancel()
        hoverTask = Task {
            try? await Task.sleep(for: .milliseconds(NotchHoverTiming.closeDelayMilliseconds))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self.vm.notchState == .open,
                   !self.isHovering,
                   !self.vm.isPopoverActive,
                   self.extensionTabInput?.keepsNotchOpen != true,
                   !SharingStateManager.shared.preventNotchClose {
                    self.vm.close()
                }
            }
        }
    }

    private var isPointerBelowNotch: Bool {
        guard let screenFrame = getScreenFrame(vm.screenUUID) else { return false }
        return NSEvent.mouseLocation.y < screenFrame.maxY - displayClosedNotchHeight
    }

    private func handleHover(_ hovering: Bool) {
        if coordinator.firstLaunch { return }
        if coordinator.screenLocked { return }   // no hover-open on the lock screen

        if !hovering, shouldRetainHoverAtScreenTopEdge() {
            return
        }
        hoverTask?.cancel()

        if hovering, isRevealingForPointer() {
            // It's for what's behind the notch that the pointer is here, unless it moves on to
            // the hardware's.
            hoverTask = Task {
                while isRevealingForPointer() {
                    try? await Task.sleep(for: .milliseconds(30))
                    guard !Task.isCancelled else { return }
                }
                if notchAvoidance.isPointerOnNotch(screenUUID: vm.screenUUID) {
                    handleHover(true)
                }
            }
            return
        }

        if hovering {
            withAnimation(animationSpring) {
                isHovering = true
            }

            // Freeze the dismiss countdown the moment the pointer arrives,
            // not when the notch finishes opening. Opening waits out
            // minimumHoverDuration plus an animation, and a notification
            // near the end of its life would expire during that — so it
            // vanished exactly as the notch opened around it.
            if notificationManager.activeNotification != nil {
                notificationManager.holdActive()
            }

            if vm.notchState == .closed && Defaults[.enableHaptics] {
                haptics.toggle()
            }

            let hasPendingWorkflow = dailyPlanningManager.isAwaitingPresentation || dailyPlanningManager.isPresenting
            guard vm.notchState == .closed,
                  !shouldDisplayNowPlayingFallbackNotice,
                  hasPendingWorkflow || Defaults[.openNotchOnHover] else { return }
            hoverTask = Task {
                try? await Task.sleep(for: .seconds(Defaults[.minimumHoverDuration]))
                // Lyrics cover the top of other windows. Pointing there is no reason to open the notch.
                while !Task.isCancelled, hasLyricsBelowNotch, isPointerBelowNotch {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                // The closed-notch quick controls work without opening the notch.
                var waitedOnQuickControl = false
                while !Task.isCancelled,
                      ClosedNotchQuickControls.holdsHoverOpen(
                          isOverControl: isOverQuickControl, holdUntil: quickControlHoldUntil, now: Date()) {
                    waitedOnQuickControl = true
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if waitedOnQuickControl {
                    try? await Task.sleep(for: .seconds(Defaults[.minimumHoverDuration]))
                }
                guard !Task.isCancelled else { return }

                await MainActor.run {
                    guard self.vm.notchState == .closed,
                          self.isHovering,
                          !self.shouldDisplayNowPlayingFallbackNotice else { return }
                    self.doOpen()
                }
            }
        } else {
            hoverTask = Task {
                try? await Task.sleep(for: .milliseconds(NotchHoverTiming.closeDelayMilliseconds))
                guard !Task.isCancelled else { return }

                await MainActor.run {
                    if self.shouldRetainHoverAtScreenTopEdge() || self.vm.isMouseHovering() {
                        return
                    }

                    withAnimation(animationSpring) {
                        self.isHovering = false
                    }
                    self.isOverQuickControl = false
                    self.quickControlHoldUntil = .distantPast

                    // Pointer left — let the notification age out again.
                    self.notificationManager.resumeDismiss()

                    if self.vm.notchState == .open,
                       !self.vm.isPopoverActive,
                       self.extensionTabInput?.keepsNotchOpen != true,
                       !SharingStateManager.shared.preventNotchClose,
                       !self.dailyPlanningManager.isFinishingSession,
                       !self.dailyPlanningManager.isSavingConclusion {
                        self.dailyPlanningManager.returnActiveSessionToPrompt()
                        self.vm.close()
                    }
                }
            }
        }
    }

    private func isRevealingForPointer() -> Bool {
        notchAvoidance.followPointer()
        return revealedSide != nil
    }

    private func shouldRetainHoverAtScreenTopEdge(
        _ location: NSPoint = NSEvent.mouseLocation
    ) -> Bool {
        guard let screenFrame = getScreenFrame(vm.screenUUID),
              isHovering || vm.notchState == .open,
              location.y >= screenFrame.maxY - 1.5
        else {
            return false
        }

        return vm.isMouseHovering(position: location)
    }

    // MARK: - Gesture Handling

    private func handleDownGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .closed else { return }

        if phase == .ended {
            withAnimation(animationSpring) { gestureProgress = .zero }
            return
        }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * 20
        }

        if translation > Defaults[.gestureSensitivity] {
            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
            doOpen()
        }
    }

    private func handleUpGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .open,
              !isExtensionTabVisible,
              coordinator.currentView != .dailyPlanning,
              !vm.isHoveringCalendar,
              !vm.isHoveringTodos,
              !vm.isHoveringLyrics,
              !vm.isScrollGestureActive else { return }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * -20
        }

        if phase == .ended {
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
        }

        if translation > Defaults[.gestureSensitivity] {
            withAnimation(animationSpring) {
                isHovering = false
            }
            if !SharingStateManager.shared.preventNotchClose {
                gestureProgress = .zero
                vm.close()
            }

            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
        }
    }

    private func handleNextTrackGesture(translation: CGFloat, phase: NSEvent.Phase) {
        handleHorizontalMediaGesture(translation: translation, phase: phase, feedback: -1) {
            musicManager.nextTrack()
        }
    }

    private func handlePreviousTrackGesture(translation: CGFloat, phase: NSEvent.Phase) {
        handleHorizontalMediaGesture(translation: translation, phase: phase, feedback: 1) {
            musicManager.previousTrack()
        }
    }

    private func handleHorizontalMediaGesture(
        translation: CGFloat,
        phase: NSEvent.Phase,
        feedback: CGFloat,
        action: () -> Void
    ) {
        // Scrolling the lyrics strip must not skip the track.
        guard isHorizontalMediaGestureContext, !vm.isHoveringLyrics else {
            resetHorizontalMediaGesture()
            return
        }
        guard phase != .ended else {
            resetHorizontalMediaGesture()
            return
        }
        guard !horizontalMediaGestureTriggered else { return }
        guard translation > Defaults[.gestureSensitivity] else { return }

        horizontalMediaGestureTriggered = true
        triggerHorizontalMediaFeedback(feedback)
        action()

        if Defaults[.enableHaptics] {
            haptics.toggle()
        }
    }

    private func resetHorizontalMediaGesture() {
        horizontalMediaGestureTriggered = false
    }

    private func triggerHorizontalMediaFeedback(_ feedback: CGFloat) {
        withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.62)) {
            horizontalMediaGestureFeedback = feedback
            if vm.notchState == .closed {
                gestureProgress = 2
            }
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            withAnimation(animationSpring) {
                horizontalMediaGestureFeedback = .zero
                if vm.notchState == .closed {
                    gestureProgress = .zero
                }
            }
        }
    }

    /// Same condition as `BoringViewCoordinator.tabSlideEnabled`, observed so the view updates.
    private var tabSlideEnabled: Bool {
        enableGestures && enableTabSwipeGesture
    }

    /// Tabs slide in from the side you're moving towards (like pages), with a fade.
    private var tabSlide: AnyTransition {
        let d = coordinator.tabDirection
        return .asymmetric(
            insertion: .offset(x: 60 * d).combined(with: .opacity),
            removal: .offset(x: -60 * d).combined(with: .opacity)
        )
    }

    private var isHorizontalMediaGestureContext: Bool {
        guard !isHoveringTabs else { return false }
        switch vm.notchState {
        case .closed:
            guard !vm.hideOnClosed else { return false }

            if coordinator.shouldShowSneakPeek(on: vm.screenUUID) {
                return coordinator.sneakPeekState(for: vm.screenUUID).type == .music
            }

            guard !coordinator.expandingView.show || coordinator.expandingView.type == .music else {
                return false
            }

            return coordinator.musicLiveActivityEnabled && (musicManager.isPlaying || !musicManager.isPlayerIdle)

        case .open:
            guard coordinator.selectedExtensionTabID == nil else { return false }
            if Defaults[.compactMode] {
                return !musicManager.isPlayerIdle && isHoveringMusicArea
            }
            return coordinator.currentView == .music && !musicManager.isPlayerIdle && isHoveringMusicArea
        }
    }
}

struct FullScreenDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let onDrop: () -> Void

    func dropEntered(info _: DropInfo) {
        isTargeted = true
    }

    func dropExited(info _: DropInfo) {
        isTargeted = false
    }

    func performDrop(info _: DropInfo) -> Bool {
        isTargeted = false
        onDrop()
        return true
    }
}

/// Covers the whole notch. It keeps the notch open while a drag is anywhere over it, and
/// takes the drop for the Shelf when `acceptsDrop` says the drop lands there.
struct GeneralDropTargetDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let acceptsDrop: Bool
    let onDrop: ([NSItemProvider]) -> Void

    /// A Shelf item dragged back onto the notch is already on the Shelf.
    private var landsOnShelf: Bool {
        acceptsDrop && !ShelfSelectionModel.shared.isDragging
    }

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: landsOnShelf ? .copy : .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        // SwiftUI sends no dropExited after a drop; left set, the flag would hold the notch open.
        isTargeted = false
        guard landsOnShelf else { return false }
        onDrop(info.itemProviders(for: ShelfDropService.supportedContentTypes))
        return true
    }
}

#Preview {
    let vm = BoringViewModel(camera: CameraModel())
    vm.open()
    return ContentView()
        .environmentObject(vm)
        .frame(width: vm.notchSize.width, height: vm.notchSize.height)
}
