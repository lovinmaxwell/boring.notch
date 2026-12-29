// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  Constants.swift
//  boringNotch
//
//  Created by Richard Kunkli on 2024. 10. 17..
//  Modified by Arsh Anwar
//

import SwiftUI
import Defaults

// MARK: - File System Paths
let documentsDirectory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    ?? URL(fileURLWithPath: NSTemporaryDirectory())
let bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "dev.lovinmaxwell.notchyard"
let appVersion = "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))"

let temporaryDirectory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    ?? URL(fileURLWithPath: NSTemporaryDirectory())
let spacing: CGFloat = 16

enum HideNotchOption: String, Defaults.Serializable {
    case always
    case nowPlayingOnly
    case never
}

struct AppLanguage: RawRepresentable, Hashable, Identifiable, Defaults.Serializable {
    static let system = AppLanguage(rawValue: "system")

    var id: String { rawValue }
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static var allCases: [AppLanguage] {
        let languages = Bundle.main.localizations
            .filter(isSelectableLocalization)
            .map(AppLanguage.init(rawValue:))
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }

        return [.system] + languages
    }

    var displayName: String {
        if self == .system {
            return NSLocalizedString(
                "System default",
                comment: "Language picker option: follow the system app language"
            )
        }

        let displayName = nativeLocale.localizedString(forIdentifier: rawValue) ?? rawValue
        return displayName.capitalized(with: nativeLocale)
    }

    private var nativeLocale: Locale {
        Locale(identifier: rawValue)
    }

    private static func isSelectableLocalization(_ identifier: String) -> Bool {
        guard identifier != "Base" else { return false }
        guard let url = Bundle.main.url(
            forResource: "Localizable",
            withExtension: "strings",
            subdirectory: nil,
            localization: identifier
        ) else {
            return false
        }

        guard
            let data = try? Data(contentsOf: url),
            let strings = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
            ) as? [String: String]
        else {
            return false
        }

        return strings.values.contains { !$0.isEmpty }
    }

    func applyAppleLanguagesOverride() {
        if self == .system {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set([rawValue], forKey: "AppleLanguages")
        }
        UserDefaults.standard.synchronize()
    }
}

enum DisplayMode: String, Codable, CaseIterable, Identifiable, Defaults.Serializable {
    case preferredDisplay
    case fallbackIfPreferredUnavailable
    case activeDisplay
    case allDisplays

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .preferredDisplay:
            "Use preferred display"
        case .fallbackIfPreferredUnavailable:
            "Automatically switch display if preferred is unavailable"
        case .activeDisplay:
            "Always follow active display"
        case .allDisplays:
            "Show on all displays"
        }
    }
}

// macOS 27 renamed the "Accessibility" privacy pane to "Device Control and
// Data Access". Read the name from Apple's private UniversalAccess auth-warn
// prompt bundle so it matches what the user sees in System Settings, falling
// back to the localized catalog strings.
enum AccessibilityPermission {
    static var displayName: String {
        if let appleName = appleLocalizedAccessibilityName() {
            return appleName
        }
        if #available(macOS 27, *) {
            return String(localized: "Device Control and Data Access")
        } else {
            return String(localized: "Accessibility")
        }
    }

    static var systemImageName: String {
        if #available(macOS 27, *) {
            return "folder.badge.gearshape"
        } else {
            return "accessibility"
        }
    }

    private static let osLocalizationPath =
        "/System/Library/PrivateFrameworks/UniversalAccess.framework/Versions/A/Resources/universalAccessAuthWarn.app/Contents/Resources/Localizable.loctable"

    private static let osPermissionKey = "window.title.accessibility"

    private static let osLocalizedNameTables: [String: [String: String]]? = {
        guard let plist = NSDictionary(contentsOfFile: osLocalizationPath) else {
            return nil
        }
        var tables: [String: [String: String]] = [:]
        for (key, value) in plist {
            guard let locale = key as? String, let entries = value as? [String: Any] else {
                continue
            }
            tables[locale] = entries.compactMapValues { $0 as? String }
        }
        return tables
    }()

    private static func appleLocalizedAccessibilityName() -> String? {
        guard let tables = osLocalizedNameTables else {
            return nil
        }
        for locale in preferredLocaleCandidates {
            if let name = tables[locale]?[osPermissionKey] {
                return name
            }
        }
        return tables["en"]?[osPermissionKey]
    }

    private static var preferredLocaleCandidates: [String] {
        let preferred = Bundle.main.preferredLocalizations + Locale.preferredLanguages
        var candidates: [String] = []
        for preference in preferred {
            let identifier = preference.replacingOccurrences(of: "-", with: "_")
            candidates.append(identifier)
            if identifier.hasPrefix("zh_Hans") {
                candidates.append("zh_CN")
            } else if identifier.hasPrefix("zh_Hant") {
                candidates.append("zh_TW")
                candidates.append("zh_HK")
            }
            if let language = identifier.split(separator: "_", maxSplits: 1).first {
                candidates.append(String(language))
            }
        }
        return candidates
    }
}

// Define notification names at file scope
extension Notification.Name {
    // MARK: - Media
    static let browserBridgeConnectionChanged = Notification.Name("browserBridgeConnectionChanged")

    // MARK: - Display
    static let selectedScreenChanged = Notification.Name("SelectedScreenChanged")
    static let notchHeightChanged = Notification.Name("NotchHeightChanged")
    static let showOnAllDisplaysChanged = Notification.Name("showOnAllDisplaysChanged")
    static let automaticallySwitchDisplayChanged = Notification.Name("automaticallySwitchDisplayChanged")

    // MARK: - Shelf
    static let expandedDragDetectionChanged = Notification.Name("expandedDragDetectionChanged")

    // MARK: - System
    static let accessibilityAuthorizationChanged = Notification.Name("accessibilityAuthorizationChanged")

    // MARK: - Sharing
    static let sharingDidFinish = Notification.Name("dev.lovinmaxwell.notchyard.sharingDidFinish")

    // MARK: - UI
    static let accentColorChanged = Notification.Name("AccentColorChanged")
}

// Media controller types for selection in settings
enum MediaControllerType: String, CaseIterable, Identifiable, Defaults.Serializable {
    case nowPlaying
    case appleMusic
    case spotify
    case youtubeMusic
    case kaset
    case youtubeMusicPWA

    var id: String { self.rawValue }

    init?(rawValue: String) {
        switch rawValue {
        case "nowPlaying", "Now Playing": self = .nowPlaying
        case "appleMusic", "Apple Music": self = .appleMusic
        case "spotify", "Spotify": self = .spotify
        case "youtubeMusic", "YouTube Music": self = .youtubeMusic
        case "kaset", "Kaset": self = .kaset
        case "youtubeMusicPWA": self = .youtubeMusicPWA
        default: return nil
        }
    }

    init?(nowPlayingBundleIdentifier bundleIdentifier: String) {
        switch bundleIdentifier {
        case "com.apple.Music":
            self = .appleMusic
        case "com.spotify.client":
            self = .spotify
        case YouTubeMusicConfiguration.default.bundleIdentifier:
            self = .youtubeMusic
        default:
            return nil
        }
    }

    var localizedResource: LocalizedStringResource {
        switch self {
        case .nowPlaying:
            "Now Playing"
        case .appleMusic:
            "Apple Music"
        case .spotify:
            "Spotify"
        case .youtubeMusic:
            "YouTube Music"
        case .kaset:
            "Kaset"
        case .youtubeMusicPWA:
            LocalizedStringResource("YouTube Music (Browser)", comment: "Music source backed by the YouTube Music website through the browser extension.")
        }
    }

    var localizedString: String {
        String(localized: localizedResource)
    }
}
// User-selectable face mood for the idle face animation shown when music is idle
enum Mood: String, CaseIterable, Identifiable, Defaults.Serializable {
    case happy
    case neutral
    case sad
    case wink
    case surprised
    
    var id: String { rawValue }
}

/// One entry in the ordered media-source priority list: which source, and whether it participates.
/// Array order == priority (earlier wins). `Now Playing` is kept last by convention (see `canonicalOrder`).
struct MediaSourceEntry: Codable, Defaults.Serializable, Hashable, Identifiable {
    let type: MediaControllerType
    var isEnabled: Bool
    var id: MediaControllerType { type }

    init(type: MediaControllerType, isEnabled: Bool) {
        self.type = type
        self.isEnabled = isEnabled
    }

    // Hand-coded so we don't require `MediaControllerType` itself to be `Codable` (it's a
    // RawRepresentable `Defaults.Serializable`, and adding `Codable` there risks a bridge ambiguity).
    // An unknown raw value (e.g. after a downgrade) fails decoding, so Defaults falls back to the default list.
    private enum CodingKeys: String, CodingKey { case type, isEnabled }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(String.self, forKey: .type)
        guard let parsed = MediaControllerType(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container,
                debugDescription: "Unknown MediaControllerType raw value: \(raw)")
        }
        self.type = parsed
        self.isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type.rawValue, forKey: .type)
        try container.encode(isEnabled, forKey: .isEnabled)
    }
}

extension MediaSourceEntry {
    /// App-specific sources first (in enum order), generic `Now Playing` pinned last.
    static var canonicalOrder: [MediaControllerType] {
        MediaControllerType.allCases.filter { $0 != .nowPlaying } + [.nowPlaying]
    }

    /// List seeded from the single-source choice when multiple sources are first turned on: the chosen
    /// source first in line, with generic `Now Playing` enabled last as the catch-all.
    static func seededList(preferred: MediaControllerType) -> [MediaSourceEntry] {
        let enabled: Set<MediaControllerType> = [preferred, .nowPlaying]
        let apps = canonicalOrder.filter { $0 != .nowPlaying }
        let ordered = (preferred == .nowPlaying ? apps : [preferred] + apps.filter { $0 != preferred }) + [.nowPlaying]
        return ordered.map { MediaSourceEntry(type: $0, isEnabled: enabled.contains($0)) }
    }

    /// Stored-key default: every source listed, only `Now Playing` enabled. Replaced by
    /// `seededList(preferred:)` the first time multiple sources are turned on.
    static var defaultList: [MediaSourceEntry] {
        canonicalOrder.map { MediaSourceEntry(type: $0, isEnabled: $0 == .nowPlaying) }
    }
}

extension Array where Element == MediaSourceEntry {
    /// Enabled sources in priority order, with `Now Playing` forced last and duplicates removed.
    var enabledTypesInPriority: [MediaControllerType] {
        let ordered = filter { $0.type != .nowPlaying } + filter { $0.type == .nowPlaying }
        var seen = Set<MediaControllerType>()
        return ordered.filter { $0.isEnabled && seen.insert($0.type).inserted }.map { $0.type }
    }
}

// Sneak peek styles for selection in settings
enum SneakPeekStyle: String, CaseIterable, Identifiable, Defaults.Serializable {
    case standard
    case inline

    var id: String { self.rawValue }

    init?(rawValue: String) {
        switch rawValue {
        case "standard", "Default": self = .standard
        case "inline", "Inline": self = .inline
        default: return nil
        }
    }

    var localizedString: String {
        switch self {
        case .standard:
            return String(localized: "Default", comment: "Sneak Peek style: Default")
        case .inline:
            return String(localized: "Inline", comment: "Sneak Peek style: Inline")
        }
    }
}

enum DropTargetShakeSensitivity: String, CaseIterable, Identifiable, Defaults.Serializable {
    case low
    case medium
    case high

    var id: String { rawValue }

    var localizedString: String {
        switch self {
        case .low:
            return String(localized: "Low", comment: "Drop target shake sensitivity: Low")
        case .medium:
            return String(localized: "Medium", comment: "Drop target shake sensitivity: Medium")
        case .high:
            return String(localized: "High", comment: "Drop target shake sensitivity: High")
        }
    }
}

// Album art display options for the closed-notch music live activity
enum AlbumArtDisplayMode: String, CaseIterable, Identifiable, Defaults.Serializable {
    case always
    case fade
    case appIcon

    var id: String { self.rawValue }

    var localizedString: String {
        switch self {
        case .always:
            return NSLocalizedString("album_art_always", comment: "Album art display: Always show")
        case .fade:
            return NSLocalizedString("album_art_fade", comment: "Album art display: Fade after 3 seconds")
        case .appIcon:
            return NSLocalizedString("album_art_app_icon", comment: "Album art display: Show app icon")
        }
    }
}

// Action to perform when Option (⌥) is held while pressing media keys
enum OptionKeyAction: String, CaseIterable, Identifiable, Defaults.Serializable {
    case openSettings
    case showOSD
    case none

    var id: String { self.rawValue }

    init?(rawValue: String) {
        switch rawValue {
        case "openSettings", "Open System Settings": self = .openSettings
        case "showOSD", "Show HUD": self = .showOSD
        case "none", "No Action": self = .none
        default: return nil
        }
    }

    var localizedString: String {
        switch self {
        case .openSettings:
            return String(localized: "Open System Settings", comment: "Option (⌥) key behavior: Open System Settings")
        case .showOSD:
            return String(localized: "Show OSD", comment: "Option (⌥) key behavior: Show OSD")
        case .none:
            return String(localized: "No action", comment: "Option (⌥) key behavior: No action")
        }
    }
}

// Haptic feedback strength levels for selection in settings
enum HapticStrength: String, CaseIterable, Identifiable, Defaults.Serializable {
    case light = "Light"
    case medium = "Medium"
    case strong = "Strong"

    var id: String { self.rawValue }

    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .light:
            return .impact(weight: .light)
        case .medium:
            return .impact(weight: .medium)
        case .strong:
            return .impact(weight: .heavy)
        }
    }
}

// Source/provider for OSD control (user-facing: "Source")
enum OSDControlSource: String, CaseIterable, Identifiable, Defaults.Serializable {
    case builtin
    case betterDisplay = "BetterDisplay"
    case lunar = "Lunar"

    var id: String { self.rawValue }

    var localizedString: String {
        switch self {
        case .builtin:
            return String(localized: "Built-in", comment: "OSD Sources: Built-in")
        case .betterDisplay:
            return "BetterDisplay"
        case .lunar:
            return "Lunar"
        }
    }
}

/// How volume and brightness changes are presented in the notch.
enum OSDPresentationMode: Hashable {
    /// Only the macOS indicator.
    case off
    /// The notch OSD follows system changes; the macOS indicator stays.
    case keepBoth
    /// Media keys are intercepted and the notch OSD replaces the macOS one.
    case replaceSystem

    init(osdReplacement: Bool, osdKeepBoth: Bool) {
        self = osdReplacement ? .replaceSystem : (osdKeepBoth ? .keepBoth : .off)
    }

    static var current: OSDPresentationMode {
        OSDPresentationMode(
            osdReplacement: Defaults[.osdReplacement], osdKeepBoth: Defaults[.osdKeepBoth])
    }
}

enum UpdateChannel: String, CaseIterable, Identifiable, Defaults.Serializable {
    case stable
    case beta
    case dev

    var id: String { rawValue }

    static var bundled: UpdateChannel {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "BNUpdateChannel") as? String,
              let channel = UpdateChannel(rawValue: value)
        else {
            return .stable
        }
        return channel
    }

    static var visibleCases: [UpdateChannel] {
        // Dev nightlies are intentionally gated away from public stable/beta builds.
        if bundled == .dev || Defaults[.updateChannel] == .dev {
            return allCases
        }
        return [.stable, .beta]
    }

    var title: String {
        switch self {
        case .stable:
            return NSLocalizedString("Stable", comment: "Update channel: stable")
        case .beta:
            return NSLocalizedString("Beta", comment: "Update channel: beta")
        case .dev:
            return NSLocalizedString("Nightly", comment: "Update channel: nightly")
        }
    }

    var feedURLString: String {
        self == .dev
            ? "https://raw.githubusercontent.com/TheBoredTeam/boring.notch/dev/updater/appcast-dev.xml"
            : "https://TheBoredTeam.github.io/boring.notch/appcast.xml"
    }

    var allowedSparkleChannels: Set<String> {
        self == .stable ? [] : [rawValue]
    }
}

enum PreferenceCompatibility {
    /// Runs before Defaults.Key registers its fallback, so a saved false is
    /// distinguishable from a missing value. Keep the old key for older builds.
    static func migratedKeyName(
        _ name: String,
        from legacyName: String,
        in defaults: UserDefaults = .standard
    ) -> String {
        if defaults.object(forKey: name) == nil,
           let legacyValue = defaults.object(forKey: legacyName) as? Bool {
            defaults.set(legacyValue, forKey: name)
        }
        return name
    }
}

// Behavior when menu bar items collide with the closed Now Playing pill
enum MenuBarCollisionBehavior: String, CaseIterable, Identifiable, Defaults.Serializable {
    case off = "Off"
    case hide = "Hide Now Playing Pill"
    case transparent = "Make Transparent"

    var id: String { self.rawValue }
}

// Auto-deactivation timeout options for keep-awake (Caffeine) feature
enum CaffeineTimeoutOption: Double, CaseIterable, Identifiable, Defaults.Serializable {
    case disabled = 0
    case oneHour = 3600
    case twoHours = 7200
    case fourHours = 14400
    case eightHours = 28800
    case twentyFourHours = 86400

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .disabled: return "Never"
        case .oneHour: return "1 Hour"
        case .twoHours: return "2 Hours"
        case .fourHours: return "4 Hours"
        case .eightHours: return "8 Hours"
        case .twentyFourHours: return "24 Hours"
        }
    }
}
/// `CaptureDestination` and `ColorFormat` live in CaptureModels.swift, which is
/// deliberately free of a Defaults dependency so the capture geometry and OCR
/// assembly stay testable in isolation. Their storage conformances are added
/// here, where Defaults is already in scope; the raw String is what persists.
extension CaptureDestination: Defaults.Serializable {}
extension ColorFormat: Defaults.Serializable {}

/// A website pinned to the Dock tab (PR 1109).
struct DockItem: Codable, Hashable, Identifiable, Defaults.Serializable {
    var id = UUID()
    var name: String
    var url: URL
    var imageURL: URL?
}

extension Defaults.Keys {
    // MARK: General
    static let appLanguage = Key<AppLanguage>("appLanguage", default: .system)
    static let menubarIcon = Key<Bool>("menubarIcon", default: true)
    static let displayMode = Key<DisplayMode>("displayMode", default: .fallbackIfPreferredUnavailable)
    static let hideDockIcon = Key<Bool>("hideDockIcon", default: true)

    // Legacy display settings retained only for one-time migration.
    static let showOnAllDisplays = Key<Bool>("showOnAllDisplays", default: false)
    static let automaticallySwitchDisplay = Key<Bool>("automaticallySwitchDisplay", default: true)
    static let followActiveDisplay = Key<Bool>("followActiveDisplay", default: false)
    static let releaseName = Key<String>("releaseName", default: "Dapper Crab 🎩🦀")
    static let updateChannel = Key<UpdateChannel>("updateChannel", default: UpdateChannel.bundled)
    static let enableScreenRecordingDetection = Key<Bool>("enableScreenRecordingDetection", default: true)
    static let showRecordingIndicator = Key<Bool>("showRecordingIndicator", default: true)

    // MARK: Behavior
    static let minimumHoverDuration = Key<TimeInterval>("minimumHoverDuration", default: 0.3)
    static let enableOpeningAnimation = Key<Bool>("enableOpeningAnimation", default: true)
    static let enableUnlockAnimation = Key<Bool>("enableUnlockAnimation", default: true)
    static let animationSpeedMultiplier = Key<Double>("animationSpeedMultiplier", default: 1.0)
    static let enableHaptics = Key<Bool>("enableHaptics", default: true)
    static let hapticStrength = Key<HapticStrength>("hapticStrength", default: .medium)
    static let openNotchOnHover = Key<Bool>("openNotchOnHover", default: true)
    static let extendHoverArea = Key<Bool>("extendHoverArea", default: false)
    static let notchHeightMode = Key<WindowHeightMode>(
        "notchHeightMode",
        default: WindowHeightMode.matchRealNotchSize
    )
    static let nonNotchHeightMode = Key<WindowHeightMode>(
        "nonNotchHeightMode",
        default: WindowHeightMode.matchMenuBar
    )
    static let nonNotchHeight = Key<CGFloat>("nonNotchHeight", default: 32)
    static let notchHeight = Key<CGFloat>("notchHeight", default: 32)
    static let nonNotchWidth = Key<CGFloat>("nonNotchWidth", default: 185)
    static let openNotchWidth = Key<CGFloat>("openNotchWidth", default: 640)
    static let openNotchHeight = Key<CGFloat>("openNotchHeight", default: 190)
    // static let openLastTabByDefault = Key<Bool>("openLastTabByDefault", default: false)
    static let showOnLockScreen = Key<Bool>("showOnLockScreen", default: false)
    static let hideFromScreenRecording = Key<Bool>("hideFromScreenRecording", default: false)

    // MARK: Appearance
    // static let alwaysShowTabs = Key<Bool>("alwaysShowTabs", default: true)
    static let showBackgroundAppIcons = Key<Bool>("showBackgroundAppIcons", default: false)
    static let showMirror = Key<Bool>("showMirror", default: false)
    static let isMirrored = Key<Bool>("isMirrored", default: true)
    static let mirrorShape = Key<MirrorShapeEnum>("mirrorShape", default: MirrorShapeEnum.rectangle)
    static let mirrorCameraID = Key<String?>("mirrorCameraID", default: nil)
    /// A Camera tab in the open notch with a larger preview from the mirror camera (PR 1792).
    static let showCameraTab = Key<Bool>("showCameraTab", default: false)
    static let settingsIconInNotch = Key<Bool>("settingsIconInNotch", default: true)
    static let showMicrophoneButtonInNotch = Key<Bool>("showMicrophoneButtonInNotch", default: true)
    static let showMuteIndicator = Key<Bool>("showMuteIndicator", default: true)
    static let lightingEffect = Key<Bool>("lightingEffect", default: true)
    static let enableShadow = Key<Bool>("enableShadow", default: true)
    static let cornerRadiusScaling = Key<Bool>("cornerRadiusScaling", default: true)
    // Glass finishes use the macOS 26 Liquid Glass renderer; older systems stay black.
    static let notchFinish = Key<NotchFinish>("notchFinish", default: defaultNotchFinish)
    // Height of the solid black area above the frosted band (Dynamic Glass only).
    static let glassLevel = Key<Double>("glassLevel", default: 0.18)
    // Heights of the frosted middle and clear footer (Dynamic Glass only).
    static let glassFrostLevel = Key<Double>("glassFrostLevel", default: 0.52)
    static let glassClearLevel = Key<Double>("glassClearLevel", default: 0.30)
    static let tintedGlass = Key<Bool>("tintedGlass", default: false)
    static let glassLipHighlightStrength = Key<Double>("glassLipHighlightStrength", default: 0.72)
    static let glassLipDispersion = Key<Double>("glassLipDispersion", default: 0.42)
    static let glassLipThickness = Key<Double>("glassLipThickness", default: 0.28)
    static var defaultNotchFinish: NotchFinish {
        // Opt-in: keep the classic black notch until the user picks a glass finish.
        .black
    }
    static let showNotHumanFace = Key<Bool>("showNotHumanFace", default: false)
    /// Time in the closed notch on displays without a physical notch, while
    /// nothing else (music, a notification) is showing there.
    static let showClockWithoutNotch = Key<Bool>("showClockWithoutNotch", default: false)
    static let clockShowsDate = Key<Bool>("clockShowsDate", default: true)
    static let showCapsLockIndicator = Key<Bool>("showCapsLockIndicator", default: true)
    static let tileShowLabels = Key<Bool>("tileShowLabels", default: false)
    static let showCalendar = Key<Bool>("showCalendar", default: false)

    // MARK: System stats
    static let systemStatsEnabled = Key<Bool>("systemStatsEnabled", default: false)
    /// Optional Stats tab gauges read through the XPC helper.
    static let systemStatsShowGPU = Key<Bool>("systemStatsShowGPU", default: false)
    static let systemStatsShowCPUTemperature = Key<Bool>("systemStatsShowCPUTemperature", default: false)
    static let showWeather = Key<Bool>("showWeather", default: false)
    static let hideCompletedReminders = Key<Bool>("hideCompletedReminders", default: true)
    static let sliderColor = Key<SliderColorEnum>(
        "sliderUseAlbumArtColor",
        default: SliderColorEnum.white
    )
    static let playerColorTinting = Key<Bool>("playerColorTinting", default: true)

    // MARK: Gestures
    static let enableGestures = Key<Bool>("enableGestures", default: true)
    static let enableHorizontalMediaGestures = Key<Bool>("enableHorizontalMediaGestures", default: false)
    static let closeGestureEnabled = Key<Bool>("closeGestureEnabled", default: true)
    /// Two-finger horizontal swipe on the open notch switches tabs, which slide in the
    /// direction of travel (PR 1792).
    static let enableTabSwipeGesture = Key<Bool>("enableTabSwipeGesture", default: false)
    /// Clicking anywhere outside the open notch closes it (PR 1792).
    static let closeNotchOnClickOutside = Key<Bool>("closeNotchOnClickOutside", default: false)
    static let gestureSensitivity = Key<CGFloat>("gestureSensitivity", default: 200.0)

    // MARK: Media playback
    static let coloredSpectrogram = Key<Bool>("coloredSpectrogram", default: true)
    static let showMediaProgressBar = Key<Bool>("showMediaProgressBar", default: false)
    static let mediaProgressBarThickness = Key<Double>("mediaProgressBarThickness", default: 2)
    static let mediaProgressBarColor = Key<SliderColorEnum>("mediaProgressBarColor", default: .albumArt)
    static let mediaProgressBarUpdateInterval = Key<Double>("mediaProgressBarUpdateInterval", default: 0.5)
    static let realtimeAudioWaveform = Key<Bool>("realtimeAudioWaveform", default: false)
    static let showNotchVisualizer = Key<Bool>("showNotchVisualizer", default: false)
    static let notchVisualizerStyle = Key<NotchVisualizerStyle>("notchVisualizerStyle", default: .bars)
    /// 0 = calm, 1 = very reactive. Narrows the auto-gain window and lowers the beat threshold.
    static let notchVisualizerSensitivity = Key<Double>("notchVisualizerSensitivity", default: 0.5)
    static let notchVisualizerMirrored = Key<Bool>("notchVisualizerMirrored", default: true)
    static let notchVisualizerPeakCaps = Key<Bool>("notchVisualizerPeakCaps", default: true)
    static let notchVisualizerBeatPulse = Key<Bool>("notchVisualizerBeatPulse", default: true)
    static let notchVisualizerLyrics = Key<Bool>("notchVisualizerLyrics", default: true)
    static let notchVisualizerAlbumColors = Key<Bool>("notchVisualizerAlbumColors", default: true)
    static let notchVisualizerColorMotion = Key<Bool>("notchVisualizerColorMotion", default: true)
    static let notchVisualizerBreathing = Key<Bool>("notchVisualizerBreathing", default: true)
    static let notchVisualizerLyricStyle = Key<NotchLyricStyle>("notchVisualizerLyricStyle", default: .karaoke)
    static let notchVisualizerLyricAlbumColor = Key<Bool>("notchVisualizerLyricAlbumColor", default: false)
    static let enableSneakPeek = Key<Bool>("enableSneakPeek", default: false)
    static let sneakPeekStyles = Key<SneakPeekStyle>("sneakPeekStyles", default: .standard)
    static let waitInterval = Key<Double>("waitInterval", default: 3)
    static let musicLiveActivityMargin = Key<CGFloat>("musicLiveActivityMargin", default: 22)
    /// How long the song-change sneak peek stays visible, in seconds.
    static let sneakPeekDuration = Key<Double>("sneakPeekDuration", default: 3)
    /// Keeps the music sneak peek on screen while the music live activity is showing.
    static let sneakPeekAlwaysVisible = Key<Bool>("sneakPeekAlwaysVisible", default: false)
    static let showShuffleAndRepeat = Key<Bool>("showShuffleAndRepeat", default: false)
    static let enableLyrics = Key<Bool>("enableLyrics", default: false)
    static let showClosedNotchLyrics = Key<Bool>("showClosedNotchLyrics", default: false)
    static let showLiveLyrics = Key<Bool>("showLiveLyrics", default: false)
    static let showRemainingTime = Key<Bool>("showRemainingTime", default: false)
    /// Lists the browser's tabs that play audio in the open notch and lets the player switch between them (Accessibility).
    static let browserTabSwitching = Key<Bool>("browserTabSwitching", default: false)
    static let showMediaSourceAppIcon = Key<Bool>("showMediaSourceAppIcon", default: true)
    static let enableParallaxTilt = Key<Bool>("enableParallaxTilt", default: false)
    static let enableFlipAnimation = Key<Bool>("enableFlipAnimation", default: false)
    static let enableWavySlider = Key<Bool>("enableWavySlider", default: false)
    static let musicControlSlots = Key<[MusicControlButton]>(
        "musicControlSlots",
        default: MusicControlButton.defaultLayout
    )
    static let musicControlSlotLimit = Key<Int>(
        "musicControlSlotLimit",
        default: MusicControlButton.defaultLayout.count
    )
    static let skipInterval = Key<Int>("skipInterval", default: 15)

    static let albumArtDisplayMode = Key<AlbumArtDisplayMode>(
        "albumArtDisplayMode",
        default: .always
    )

    // MARK: Battery
    static let showPowerStatusNotifications = Key<Bool>("showPowerStatusNotifications", default: true)
    static let showBatteryIndicator = Key<Bool>("showBatteryIndicator", default: true)
    static let showBatteryPercentage = Key<Bool>("showBatteryPercentage", default: true)
    static let showPowerStatusIcons = Key<Bool>("showPowerStatusIcons", default: true)
    static let showChargingWattage = Key<Bool>("showChargingWattage", default: true)

    // MARK: Caffeine (Keep Awake)
    static let caffeineEnabled = Key<Bool>("caffeineEnabled", default: false)
    static let caffeineLowBatteryCutoff = Key<Int>("caffeineLowBatteryCutoff", default: 10)
    static let caffeineSafetyTimeout = Key<CaffeineTimeoutOption>("caffeineSafetyTimeout", default: .twentyFourHours)
    
    // MARK: Downloads
    static let enableDownloadListener = Key<Bool>("enableDownloadListener", default: true)
    static let enableSafariDownloads = Key<Bool>("enableSafariDownloads", default: true)
    static let selectedDownloadIndicatorStyle = Key<DownloadIndicatorStyle>("selectedDownloadIndicatorStyle", default: DownloadIndicatorStyle.progress)
    static let selectedDownloadIconStyle = Key<DownloadIconStyle>("selectedDownloadIconStyle", default: DownloadIconStyle.onlyAppIcon)

    // MARK: OSD
    static let osdReplacement = Key<Bool>(PreferenceCompatibility.migratedKeyName("osdReplacement", from: "hudReplacement"), default: false)
    static let inlineOSD = Key<Bool>(PreferenceCompatibility.migratedKeyName("inlineOSD", from: "inlineHUD"), default: false)
    /// Shows the notch OSD next to the macOS indicator when volume or
    /// brightness change, without intercepting the keys (no Accessibility
    /// access). Ignored while `osdReplacement` is on. Off by default.
    static let osdKeepBoth = Key<Bool>("osdKeepBoth", default: false)

    // MARK: Pomodoro
    static let enablePomodoro = Key<Bool>("enablePomodoro", default: true)
    static let pomodoroFocusMinutes = Key<Int>("pomodoroFocusMinutes", default: 25)
    static let pomodoroShortBreakMinutes = Key<Int>("pomodoroShortBreakMinutes", default: 5)
    static let pomodoroLongBreakMinutes = Key<Int>("pomodoroLongBreakMinutes", default: 15)
    static let pomodoroSessionsBeforeLongBreak = Key<Int>("pomodoroSessionsBeforeLongBreak", default: 4)
    static let pomodoroAutoStartNext = Key<Bool>("pomodoroAutoStartNext", default: false)
    static let pomodoroPlaySound = Key<Bool>("pomodoroPlaySound", default: true)
    static let pomodoroShowInClosedNotch = Key<Bool>("pomodoroShowInClosedNotch", default: true)
    /// Hide the listed apps while a focus phase is running. Off by default.
    static let pomodoroBlockApps = Key<Bool>("pomodoroBlockApps", default: false)
    static let pomodoroBlockedApps = Key<Set<String>>("pomodoroBlockedApps", default: [])

    /// Records completed focus sessions and shows today's focus time on the Timer tab. Off by default.
    static let pomodoroShowStats = Key<Bool>("pomodoroShowStats", default: false)
    /// Completed focus sessions per local day ("yyyy-MM-dd"), kept for the last few weeks.
    static let pomodoroStats = Key<[String: PomodoroDayStat]>("pomodoroStats", default: [:])
    /// Adds an offline, synthesized focus-sound strip to the Timer tab. Off by default.
    static let pomodoroAmbientSounds = Key<Bool>("pomodoroAmbientSounds", default: false)
    static let pomodoroAmbientVolume = Key<Double>("pomodoroAmbientVolume", default: 0.6)
    // MARK: Bluetooth accessories
    static let showBluetoothAccessories = Key<Bool>("showBluetoothAccessories", default: false)
    /// Adds a Battery tab with the Mac battery next to connected AirPods (left, right and
    /// charging case) and other Bluetooth accessories (PR 1752). Off by default: reading
    /// accessory batteries needs Bluetooth access.
    static let showBatteryPage = Key<Bool>("showBatteryPage", default: false)

    // MARK: Layout
    /// Uses a bounded smaller workspace with compact-capable tabs below it.
    /// Off by default so existing users keep the layout they already have.
    static let compactMode = Key<Bool>("compactMode", default: false)
    /// Standard mode keeps its full workspace and header controls; only the
    /// tab switcher moves below the notch. Compact mode always floats tabs.
    static let floatingTabsInStandardMode = Key<Bool>("floatingTabsInStandardMode", default: false)

    // MARK: Notifications
    /// Off by default: mirroring banners needs Accessibility access.
    static let notificationLiveActivity = Key<Bool>("notificationLiveActivity", default: false)
    static let notificationsFromAllApps = Key<Bool>("notificationsFromAllApps", default: false)
    static let notificationAllowedApps = Key<Set<String>>(
        "notificationAllowedApps",
        default: []
    )
    /// Opens the notch on its own when a notification arrives, so it can be
    /// read without hovering. Off by default: the closed-notch indicator stays
    /// the standard behaviour.
    static let notificationAutoExpand = Key<Bool>("notificationAutoExpand", default: false)
    /// Seconds a notification stays before it is dismissed; 0 keeps it until
    /// the user dismisses it. 8 was the fixed duration before this setting.
    static let notificationDisplayDuration = Key<Double>("notificationDisplayDuration", default: 8)
    /// Notifications tab (PR 899): a session history of the mirrored banners. Off by default;
    /// the history lives in memory only and is never written to disk.
    static let notificationHistoryEnabled = Key<Bool>("notificationHistoryEnabled", default: false)
    static let enableGradient = Key<Bool>("enableGradient", default: false)
    static let systemEventIndicatorShadow = Key<Bool>("systemEventIndicatorShadow", default: false)
    static let systemEventIndicatorUseAccent = Key<Bool>("systemEventIndicatorUseAccent", default: false)
    static let showOpenNotchOSD = Key<Bool>(PreferenceCompatibility.migratedKeyName("showOpenNotchOSD", from: "showOpenNotchHUD"), default: true)
    static let showOpenNotchOSDPercentage = Key<Bool>(PreferenceCompatibility.migratedKeyName("showOpenNotchOSDPercentage", from: "showOpenNotchHUDPercentage"), default: true)
    static let showClosedNotchOSDPercentage = Key<Bool>(PreferenceCompatibility.migratedKeyName("showClosedNotchOSDPercentage", from: "showClosedNotchHUDPercentage"), default: false)
    // Option key modifier behaviour for media keys
    static let optionKeyAction = Key<OptionKeyAction>("optionKeyAction", default: OptionKeyAction.openSettings)
    // Key presses per full volume/brightness range when Boring Notch handles media keys
    static let osdKeyStepCount = Key<Int>("osdKeyStepCount", default: 16)
    // Brightness/volume/keyboard source selection
    static let osdBrightnessSource = Key<OSDControlSource>("osdBrightnessSource", default: .builtin)
    static let osdVolumeSource = Key<OSDControlSource>("osdVolumeSource", default: .builtin)

    // MARK: Shelf
    static let boringShelf = Key<Bool>("boringShelf", default: true)
    static let openShelfByDefault = Key<Bool>("openShelfByDefault", default: true)
    static let shelfTapToOpen = Key<Bool>("shelfTapToOpen", default: true)
    static let quickShareProvider = Key<String>("quickShareProvider", default: QuickShareProvider.defaultProvider.id)
    static let copyOnDrag = Key<Bool>("copyOnDrag", default: false)
    static let autoRemoveShelfItems = Key<Bool>("autoRemoveShelfItems", default: false)
    static let expandedDragDetection = Key<Bool>("expandedDragDetection", default: true)
    static let expandedDragDetectionHeight = Key<Double>("expandedDragDetectionHeight", default: Double(openNotchSize.height))
    /// Security-scoped bookmark of the folder linked to the shelf; nil leaves the shelf unlinked.
    static let linkedShelfFolderBookmark = Key<Data?>("linkedShelfFolderBookmark", default: nil)
    static let linkedShelfRecentItemLimit = Key<Int>("linkedShelfRecentItemLimit", default: 4)
    static let showRecentShelfItemOnHome = Key<Bool>("showRecentShelfItemOnHome", default: false)
    static let reverseShelfOrdering = Key<Bool>("reverseShelfOrdering", default: false)
    /// Shelf tile and context-menu item that summarize PDFs with on-device Apple Intelligence (macOS 26+).
    static let appleIntelligencePDFSummary = Key<Bool>("appleIntelligencePDFSummary", default: false)
    // Keep the stored key names for compatibility with existing preferences.
    static let floatingDropTarget = Key<Bool>("floatingShelf", default: true)
    static let floatingDropTargetShakeTrigger = Key<Bool>("floatingShelfShakeTrigger", default: true)
    static let floatingDropTargetShiftTrigger = Key<Bool>("floatingShelfShiftTrigger", default: true)
    static let floatingDropTargetShakeSensitivity = Key<DropTargetShakeSensitivity>("floatingShelfShakeSensitivity", default: .medium)

    // MARK: Notch tabs
    /// Which tab the notch opens on. Falls back to the first enabled tab when
    /// the stored one has been switched off in Settings.
    static let defaultNotchView = Key<NotchViews>("defaultNotchView", default: .music)

    // MARK: Clipboard
    // Opt-in: a background recorder of everything copied should never switch itself on.
    static let clipboardHistoryEnabled = Key<Bool>("clipboardHistoryEnabled", default: false)
    static let clipboardHistoryLimit = Key<Int>("clipboardHistoryLimit", default: 50)
    static let clipboardCaptureText = Key<Bool>("clipboardCaptureText", default: true)
    static let clipboardCaptureLinks = Key<Bool>("clipboardCaptureLinks", default: true)
    static let clipboardCaptureImages = Key<Bool>("clipboardCaptureImages", default: true)
    static let clipboardCaptureFiles = Key<Bool>("clipboardCaptureFiles", default: true)
    static let clipboardIgnoreConcealed = Key<Bool>("clipboardIgnoreConcealed", default: true)
    /// Clicking an entry also presses ⌘V in the frontmost app through the XPC helper,
    /// which needs Accessibility permission (PR 1792).
    static let clipboardPasteOnClick = Key<Bool>("clipboardPasteOnClick", default: false)

    // MARK: Todos
    static let showTodosTab = Key<Bool>("showTodosTab", default: true)
    static let todosCheckboxColor = Key<Color>("todosCheckboxColor", default: .white)
    static let todosAutoRemoveDelay = Key<Double>("todosAutoRemoveDelay", default: 1.5)
    
    // MARK: Time & date tabs (PR 1369)
    static let showTimeTab = Key<Bool>("showTimeTab", default: false)
    static let showDateTab = Key<Bool>("showDateTab", default: false)

    // MARK: Notes
    static let enableNotes = Key<Bool>("enableNotes", default: false)
    static let showAppleNotesContent = Key<Bool>("showAppleNotesContent", default: true)
    static let managedAppleNoteIDs = Key<[String]>("managedAppleNoteIDs", default: [])
    static let pinnedAppleNoteIDs = Key<[String]>("pinnedAppleNoteIDs", default: [])
    static let appleNoteColorOverrides = Key<[String: Int]>("appleNoteColorOverrides", default: [:])
    
    // MARK: External displays (DDC/CI brightness through the XPC helper)
    static let showDisplayTab = Key<Bool>("showDisplayTab", default: false)
    static let showHomeBrightnessSlider = Key<Bool>("showHomeBrightnessSlider", default: false)

    // MARK: Spotify playlists (added by link)
    static let showPlaylistButton = Key<Bool>("showPlaylistButton", default: false)
    static let homeShowsPlaylists = Key<Bool>("homeShowsPlaylists", default: false)
    static let spotifyAdded = Key<[SpotifyPlaylist]>("spotifyAdded", default: [])

    // MARK: Calendar
    static let showMonthOnHome = Key<Bool>("showMonthOnHome", default: false)
    static let calendarSelectionState = Key<CalendarSelectionState>("calendarSelectionState", default: .all)
    // Google sign-in (the sign-in itself is in the Keychain)
    static let googleClientID = Key<String>("googleClientID", default: "")
    static let googleAccountEmail = Key<String?>("googleAccountEmail", default: nil)
    static let googleCalendars = Key<[SavedGoogleCalendar]>("googleCalendars", default: [])
    static let hideAllDayEvents = Key<Bool>("hideAllDayEvents", default: false)
    static let showFullEventTitles = Key<Bool>("showFullEventTitles", default: false)
    static let autoScrollToNextEvent = Key<Bool>("autoScrollToNextEvent", default: true)

    // MARK: Menu Bar
    // Whether the Accessibility permission was asked for already, to keep off menu bar items
    static let didRequestMenuBarAccess = Key<Bool>("didRequestMenuBarAccess", default: false)
    static let calendarWeekView = Key<Bool>("calendarWeekView", default: false)
    /// Whether the calendar tab shows the event list under the date picker.
    /// Off leaves just the calendar itself.
    static let showCalendarEvents = Key<Bool>("showCalendarEvents", default: true)
    static let calendarTimelineScale = Key<Double>("calendarTimelineScale", default: 1.0)
    static let calendarPaneTimelineScale = Key<Double>("calendarPaneTimelineScale", default: 1.0)
    static let calendarTabLayout = Key<CalendarTabLayout>("calendarTabLayout", default: .dial)
    static let weekStartDay = Key<WeekStartDay>("weekStartDay", default: .system)
    static let joinMeetingOnEventTap = Key<Bool>("joinMeetingOnEventTap", default: true)
    /// What fills the calendar on a day with no events. Defaults to the original message.
    static let calendarEmptyDayContent = Key<CalendarEmptyDayContent>("calendarEmptyDayContent", default: .noEventsMessage)
    /// City for the weather and sunrise & sunset options.
    static let calendarWeatherPlace = Key<CalendarPlace?>("calendarWeatherPlace", default: nil)
    /// City for the world clock option.
    static let calendarWorldClockPlace = Key<CalendarPlace?>("calendarWorldClockPlace", default: nil)

    // MARK: Face Mood (default can be changed here)
    static let selectedMood = Key<Mood>("selectedMood", default: .sad)
    
    // MARK: Fullscreen Media Detection
    static let hideNotchOption = Key<HideNotchOption>("hideNotchOption", default: .nowPlayingOnly)

    // MARK: Menu Bar Collision Detection
    static let menuBarCollisionBehavior = Key<MenuBarCollisionBehavior>("menuBarCollisionBehavior", default: .off)

    // MARK: Wellness
    /// 20-20-20 eye-break reminders in the closed notch. Off by default.
    static let eyeBreakEnabled = Key<Bool>("eyeBreakEnabled", default: false)
    static let eyeBreakIntervalMinutes = Key<Int>("eyeBreakIntervalMinutes", default: 20)
    static let eyeBreakDurationSeconds = Key<Int>("eyeBreakDurationSeconds", default: 20)
    static let eyeBreakSnoozeMinutes = Key<Int>("eyeBreakSnoozeMinutes", default: 5)
    static let eyeBreakSoundEnabled = Key<Bool>("eyeBreakSoundEnabled", default: true)
    static let eyeBreakPauseMediaOnPopup = Key<Bool>("eyeBreakPauseMediaOnPopup", default: false)
    
    // MARK: Media Controller
    static let mediaController = Key<MediaControllerType>("mediaController", default: defaultMediaController)
    static let pearAPIPort = Key<Int>("pearAPIPort", default: YouTubeMusicConfiguration.defaultPort)
    static let didChooseMediaController = Key<Bool>("didChooseMediaController", default: false)
    static let didMigrateMediaControllerChoice = Key<Bool>("didMigrateMediaControllerChoice", default: false)
    static let lastSupportedNowPlayingBundleIdentifier = Key<String?>(
        "lastSupportedNowPlayingBundleIdentifier",
        default: nil
    )
    /// Opt-in: several media sources at once. The notch shows whichever enabled source is audibly
    /// playing, preferring the one higher in `mediaSourcePriority`. Off = the single `mediaController`.
    static let enableMultipleMediaSources = Key<Bool>("enableMultipleMediaSources", default: false)
    /// Ordered, per-entry-toggleable media-source priority list used when multiple sources are on.
    /// Array order == priority (earlier wins); `Now Playing` is always treated as last.
    static let mediaSourcePriority = Key<[MediaSourceEntry]>("mediaSourcePriority", default: MediaSourceEntry.defaultList)
    /// Set once `mediaSourcePriority` has been seeded from the single-source choice.
    static let didSeedMediaSourcePriority = Key<Bool>("didSeedMediaSourcePriority", default: false)

    // MARK: Live Activities
    /// Surfaces a calendar event in the notch shortly before it starts, with a
    /// one-click join for events that carry a video link. Off by default: it
    /// needs Calendar access, which is not something to start using silently.
    static let meetingLiveActivity = Key<Bool>("meetingLiveActivity", default: false)
    static let meetingLeadTimeMinutes = Key<Int>("meetingLeadTimeMinutes", default: 2)
    /// How long after the start the alert keeps showing. Past this the meeting
    /// is either happening or was skipped, and a permanent banner is noise.
    static let meetingLingerMinutes = Key<Int>("meetingLingerMinutes", default: 5)
    /// When on, only events that can actually be joined are surfaced.
    static let meetingRequiresJoinLink = Key<Bool>("meetingRequiresJoinLink", default: false)

    /// Shows an indicator while any process has the microphone open — a call,
    /// or macOS dictation.
    static let microphoneLiveActivity = Key<Bool>("microphoneLiveActivity", default: false)
    // MARK: Capture
    /// Off by default: it adds a tab and asks for Screen Recording, which is
    /// not something to spring on someone after an update.
    static let captureEnabled = Key<Bool>("captureEnabled", default: false)
    /// The shelf is the default destination — it is the one that needs no
    /// extra permission and the app already knows how to preview and share
    /// from it.
    static let captureDestination = Key<CaptureDestination>("captureDestination", default: .shelf)
    static let captureColorFormat = Key<ColorFormat>("captureColorFormat", default: .hex)
    static let capturePlaySound = Key<Bool>("capturePlaySound", default: true)

    // MARK: Bible Verse
    /// Shows the "Verse" notch tab, which fetches a verse from bible-api.com while it is open.
    static let showBibleVerse = Key<Bool>("showBibleVerse", default: false)

    // MARK: Last.fm Scrobbling
    /// Sends played tracks to last.fm. Off by default; the API key, secret and
    /// session key live in the Keychain (`LastFMCredentialStore`), never here.
    static let lastFmEnabled = Key<Bool>("lastFmEnabled", default: false)
    /// The signed-in last.fm account name, shown in Settings. Not a secret.
    static let lastFmUsername = Key<String?>("lastFmUsername", default: nil)

    // MARK: Spotify Queue
    /// Shows the Spotify "up next" queue (Spotify Web API) behind a music control.
    /// Off by default; the OAuth refresh token lives in the Keychain.
    static let enableSpotifyQueue = Key<Bool>("enableSpotifyQueue", default: false)
    /// Client ID of the user's own Spotify app (public in the PKCE flow, so not a secret).
    static let spotifyClientID = Key<String>("spotifyClientID", default: "")
    // MARK: Browser Bridge (YouTube Music web player)
    // The pairing token is a secret and lives in the Keychain (BrowserBridgePairing).
    static let browserBridgePort = Key<Int>("browserBridgePort", default: Int(BrowserBridgeConfiguration.defaultPort))

    // MARK: Advanced Settings
    static let useCustomAccentColor = Key<Bool>("useCustomAccentColor", default: false)
    static let customAccentColorData = Key<Data?>("customAccentColorData", default: nil)
    // Notch border (outline drawn around the notch shape)
    static let useCustomBorderColor = Key<Bool>("useCustomBorderColor", default: false)
    static let customBorderColorData = Key<Data?>("customBorderColorData", default: nil)
    static let notchBorderWidth = Key<Double>("notchBorderWidth", default: 1.5)
    // Show or hide the title bar
    static let hideTitleBar = Key<Bool>("hideTitleBar", default: true)
    static let hideNonNotchedFromMissionControl = Key<Bool>("hideNonNotchedFromMissionControl", default: true)
    // Normalize scroll/gesture direction so when macOS "Natural scrolling" is disabled, it doesn't invert gestures
    static let normalizeGestureDirection = Key<Bool>("normalizeGestureDirection", default: true)

    // Keep the default stable. Runtime availability is handled by MusicManager.
    static var defaultMediaController: MediaControllerType {
        .nowPlaying
    }

    // MARK: Dock (PR 1109)
    static let dockItems = Key<[DockItem]>("dockItems", default: [])
    static let showDock = Key<Bool>("showDock", default: false)
    static let showDockLabels = Key<Bool>("showDockLabels", default: false)
    static let dockMaxItemsPerColumn = Key<Int>("dockMaxItemsPerColumn", default: 3)

    static let didClearLegacyURLCacheV1 = Key<Bool>("didClearLegacyURLCache_v1", default: false)

    // MARK: Screen Time
    static let screenTimeEnabled = Key<Bool>("screenTimeEnabled", default: false)
    static let screenTimeResetHour = Key<Int>("screenTimeResetHour", default: 0)
    static let screenTimeResetMinute = Key<Int>("screenTimeResetMinute", default: 0)
    static let screenTimeRetentionDays = Key<Int>("screenTimeRetentionDays", default: 30)
    static let screenTimeIgnoredApps = Key<[String]>("screenTimeIgnoredApps", default: [])
    static let screenTimeCategoryOverrides = Key<[String: String]>("screenTimeCategoryOverrides", default: [:])
    static let screenTimeCategoryColors = Key<[String: String]>("screenTimeCategoryColors", default: [:])
    static let screenTimeStore = Key<UsageStore>("screenTimeStore", default: UsageStore())
}

/// What the calendar tab shows.
enum CalendarTabLayout: String, CaseIterable, Identifiable, Defaults.Serializable {
    /// The day dial (or week strip) above the day's event list.
    case dial
    /// The day dial stacked vertically beside the day's event list (PR 958).
    case verticalDial
    /// A scrollable, time-scaled timeline with a month switcher (PR 1524).
    case timeline
    /// Vertically stacked day timelines in a taller notch (PR 1528).
    case dayStack

    var id: String { rawValue }

    var localizedName: LocalizedStringKey {
        switch self {
        case .dial: "Day dial and events"
        case .verticalDial: "Vertical day dial"
        case .timeline: "Timeline"
        case .dayStack: "Stacked days"
        }
    }
}
// UsageStore is Codable; opt it into Defaults persistence via the Codable bridge.
extension UsageStore: Defaults.Serializable {}
