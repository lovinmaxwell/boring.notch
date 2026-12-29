//
//  LockScreenSettings.swift
//  Notchyard
//
//  Settings for the lock-screen widgets and the unlock sound.
//

import Defaults
import Foundation

/// Which side of the lock screen the widget column sits on. The middle is kept free for the
/// system clock (top) and the password field (bottom).
enum LockScreenWidgetSide: String, CaseIterable, Identifiable, Defaults.Serializable {
    case left
    case right

    var id: String { rawValue }

    var title: String {
        switch self {
        case .left: String(localized: "Left")
        case .right: String(localized: "Right")
        }
    }
}

extension Defaults.Keys {
    // MARK: Lock-screen widgets (all off until the user turns them on)
    static let lockScreenMusicCard = Key<Bool>("lockScreenMusicCard", default: false)
    static let lockScreenInfoRow = Key<Bool>("lockScreenInfoRow", default: false)
    static let lockScreenInfoClock = Key<Bool>("lockScreenInfoClock", default: true)
    static let lockScreenInfoBattery = Key<Bool>("lockScreenInfoBattery", default: true)
    static let lockScreenInfoNextEvent = Key<Bool>("lockScreenInfoNextEvent", default: true)
    static let lockScreenWidgetSide = Key<LockScreenWidgetSide>("lockScreenWidgetSide", default: .left)
    /// Keeps track titles, artwork and event names off the lock screen. On by default.
    static let lockScreenHidePrivateDetails = Key<Bool>("lockScreenHidePrivateDetails", default: true)

    // MARK: Unlock sound (off by default)
    static let unlockSoundEnabled = Key<Bool>("unlockSoundEnabled", default: false)
    /// A macOS system sound name such as "Glass", used unless `unlockSoundUsesCustomFile`.
    static let unlockSoundSystemName = Key<String>("unlockSoundSystemName", default: "Glass")
    static let unlockSoundUsesCustomFile = Key<Bool>("unlockSoundUsesCustomFile", default: false)
    /// File name of the user's own sound, copied into the app's own Application Support folder.
    static let unlockSoundCustomFileName = Key<String?>("unlockSoundCustomFileName", default: nil)
    static let unlockSoundVolume = Key<Double>("unlockSoundVolume", default: 0.6)
}

/// Every setting the lock-screen widget rules read, captured at one moment.
struct LockScreenWidgetSettings: Equatable {
    var showOnLockScreen: Bool
    var musicCard: Bool
    var infoRow: Bool
    var clock: Bool
    var battery: Bool
    var nextEvent: Bool
    var hidePrivateDetails: Bool
    var side: LockScreenWidgetSide

    static var current: LockScreenWidgetSettings {
        LockScreenWidgetSettings(
            showOnLockScreen: Defaults[.showOnLockScreen],
            musicCard: Defaults[.lockScreenMusicCard],
            infoRow: Defaults[.lockScreenInfoRow],
            clock: Defaults[.lockScreenInfoClock],
            battery: Defaults[.lockScreenInfoBattery],
            nextEvent: Defaults[.lockScreenInfoNextEvent],
            hidePrivateDetails: Defaults[.lockScreenHidePrivateDetails],
            side: Defaults[.lockScreenWidgetSide]
        )
    }
}
