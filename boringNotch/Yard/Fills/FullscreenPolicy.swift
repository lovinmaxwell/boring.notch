//
//  FullscreenPolicy.swift
//  Notchyard
//
//  When a full-screen app hides the closed notch, and which live activities may
//  still show over full-screen apps.
//

import Defaults
import Foundation

/// The closed-notch content that has its own "show over full-screen apps" switch.
enum FullscreenActivityKind: String, CaseIterable, Identifiable, Defaults.Serializable {
    case music
    case timer
    /// The countdown timers of the Timers workspace.
    case countdowns
    case meetings
    case notifications
    case eyeBreak
    case microphone
    case agents
    case keepAwake
    case screenRecording
    case extensions
    /// Plug, unplug and battery notices, and Bluetooth accessory connections.
    case powerAndBluetooth
    /// Volume, brightness and keyboard backlight indicators.
    case systemIndicators

    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: String(localized: "Now Playing")
        case .timer: String(localized: "Focus timer")
        case .countdowns: String(localized: "Timers")
        case .meetings: String(localized: "Meetings")
        case .notifications: String(localized: "Notifications")
        case .eyeBreak: String(localized: "Eye breaks")
        case .microphone: String(localized: "Microphone in use")
        case .agents: String(localized: "Coding agents")
        case .keepAwake: String(localized: "Keep Awake")
        case .screenRecording: String(localized: "Screen recording")
        case .extensions: String(localized: "Extension activities")
        case .powerAndBluetooth: String(localized: "Battery and Bluetooth notices")
        case .systemIndicators: String(localized: "Volume and brightness")
        }
    }

    /// Power and Bluetooth notices and the volume and brightness indicators already showed
    /// over full-screen apps; everything else was hidden.
    static let shownByDefault: Set<FullscreenActivityKind> = [.powerAndBluetooth, .systemIndicators]

    init(_ item: LiveActivityItem) {
        switch item {
        case .notification: self = .notifications
        case .meeting: self = .meetings
        case .eyeBreak: self = .eyeBreak
        case .microphone: self = .microphone
        case .music: self = .music
        case .pomodoro: self = .timer
        case .countdown: self = .countdowns
        case .keepAwake: self = .keepAwake
        case .agents: self = .agents
        case .extensionActivity: self = .extensions
        }
    }
}

extension Defaults.Keys {
    /// Closed-notch content that still shows while a full-screen app hides the notch.
    static let fullscreenShownActivities = Key<Set<FullscreenActivityKind>>(
        "fullscreenShownActivities", default: FullscreenActivityKind.shownByDefault)
}

enum FullscreenPolicy {
    /// Whether a full-screen space (or a full-screen presentation) on a display hides the
    /// closed notch there.
    /// - Parameters:
    ///   - runsMediaApp: the full-screen app is the one playing media; nil when nothing plays.
    ///   - displayHasNotch: the display has a camera housing.
    static func hidesNotch(option: HideNotchOption, runsMediaApp: Bool?, displayHasNotch: Bool) -> Bool {
        switch option {
        case .always: true
        case .nowPlayingOnly: runsMediaApp ?? true
        case .withoutNotchOnly: !displayHasNotch
        case .never: false
        }
    }

    /// The live activities still shown while full-screen hiding is in effect.
    static func visibleActivities(
        _ items: [LiveActivityItem], fullscreenHiding: Bool, shown: Set<FullscreenActivityKind>
    ) -> [LiveActivityItem] {
        guard fullscreenHiding else { return items }
        return items.filter { shown.contains(FullscreenActivityKind($0)) }
    }

    /// Whether `kind` shows right now.
    static func allows(_ kind: FullscreenActivityKind, fullscreenHiding: Bool, shown: Set<FullscreenActivityKind>) -> Bool {
        !fullscreenHiding || shown.contains(kind)
    }
}
