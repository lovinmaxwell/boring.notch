//
//  MusicControlButton.swift
//  boringNotch
//
//  Created by Alexander on 2025-11-16.
//

import Defaults
import Foundation

enum MusicControlButton: String, CaseIterable, Identifiable, Codable, Defaults.Serializable {
    case shuffle
    case previous
    case playPause
    case next
    case repeatMode
    case volume
    case favorite
    case goBackward
    case goForward
    case share
    case mediaOutput
    case queue
    case appVolume
    case none

    var id: String { rawValue }

    /// Shuffle and media output round out the default row. The previous
    /// default left two empty slots, so a fresh install showed only three
    /// transport buttons with dead space either side.
    static let defaultLayout: [MusicControlButton] = [
        .shuffle,
        .previous,
        .playPause,
        .next,
        .mediaOutput
    ]

    static let minSlotCount: Int = 3
    static let maxSlotCount: Int = 5

    /// The palette offered in Settings. The queue control is only offered while the Spotify queue
    /// or the Apple Music list is turned on, the App Volume control while per-app volume is on.
    static var pickerOptions: [MusicControlButton] {
        var options = basePickerOptions
        if Defaults[.enableSpotifyQueue] || Defaults[.appleMusicPlayingNextEnabled] {
            options.append(.queue)
        }
        if Defaults[.appVolumeMixerEnabled] {
            options.append(.appVolume)
        }
        return options
    }

    private static let basePickerOptions: [MusicControlButton] = [
        .shuffle,
        .previous,
        .playPause,
        .next,
        .repeatMode,
        .favorite,
        .share,
        .volume,
        .goBackward,
        .goForward,
        .mediaOutput
    ]

    static let supportedSkipSymbolIntervals: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]

    static func backwardIconName(for seconds: Int) -> String {
        let clamped = max(1, seconds)
        return supportedSkipSymbolIntervals.contains(clamped) ? "gobackward.\(clamped)" : "gobackward"
    }

    static func forwardIconName(for seconds: Int) -> String {
        let clamped = max(1, seconds)
        return supportedSkipSymbolIntervals.contains(clamped) ? "goforward.\(clamped)" : "goforward"
    }

    var label: String {
        switch self {
        case .shuffle:
            return String(localized: "Shuffle")
        case .previous:
            return String(localized: "Previous")
        case .playPause:
            return String(localized: "Play/Pause")
        case .next:
            return String(localized: "Next")
        case .repeatMode:
            return String(localized: "Repeat")
        case .volume:
            return String(localized: "Volume")
        case .favorite:
            return String(localized: "Favorite")
        case .goBackward:
            return String(localized: "Backward \(max(1, Defaults[.skipInterval]))s")
        case .goForward:
            return String(localized: "Forward \(max(1, Defaults[.skipInterval]))s")
        case .share:
            return String(localized: "Share")
        case .mediaOutput:
            return String(localized: "Audio output")
        case .queue:
            return String(localized: "Up next", comment: "Music control that lists the songs queued to play next")
        case .appVolume:
            return String(localized: "App volume", comment: "Music control that opens the per-app volume panel")
        case .none:
            return String(localized: "Empty slot")
        }
    }

    func actionLabel(isPlaying: Bool, isFavorite: Bool) -> String {
        switch self {
        case .playPause:
            return isPlaying ? String(localized: "Pause") : String(localized: "Play")
        case .favorite:
            return isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites")
        default:
            return label
        }
    }

    func label(for skipInterval: Int) -> String {
        let interval = max(1, skipInterval)
        switch self {
        case .goBackward:
            return String(localized: "Backward \(interval)s")
        case .goForward:
            return String(localized: "Forward \(interval)s")
        default:
            return label
        }
    }

    var iconName: String {
        switch self {
        case .shuffle:
            return "shuffle"
        case .previous:
            return "backward.fill"
        case .playPause:
            return "playpause"
        case .next:
            return "forward.fill"
        case .repeatMode:
            return "repeat"
        case .volume:
            return "speaker.wave.2.fill"
        case .favorite:
            return "heart"
        case .goBackward:
            return Self.backwardIconName(for: Defaults[.skipInterval])
        case .goForward:
            return Self.forwardIconName(for: Defaults[.skipInterval])
        case .share:
            return "link"
        case .mediaOutput:
            // Placeholder for the settings picker; the live button swaps in
            // the actual route's glyph (Mac / headphones / AirPods).
            return "macbook"
        case .queue:
            return "line.3.horizontal"
        case .appVolume:
            return "slider.horizontal.3"
        case .none:
            return ""
        }
    }

    func iconName(for skipInterval: Int) -> String {
        switch self {
        case .goBackward:
            return Self.backwardIconName(for: skipInterval)
        case .goForward:
            return Self.forwardIconName(for: skipInterval)
        default:
            return iconName
        }
    }

    var prefersLargeScale: Bool {
        self == .playPause
    }
}
