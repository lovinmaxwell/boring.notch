//
//  PlaybackState.swift
//  boringNotch
//
//  Created by Alexander on 2025-03-29.
//

import Foundation

enum RepeatMode: Int, Codable {
    case off = 1
    case one = 2
    case all = 3

    /// The order Apple Music, Spotify and the system Now Playing UI step through.
    var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}

/// Counts shuffle, repeat and favorite commands whose result the UI already shows.
/// While any is in flight, reads from the player keep the shown values: a read that
/// races the command would otherwise flip the button back for a moment.
struct PendingModeCommands {
    private var count = 0

    var isActive: Bool { count > 0 }

    mutating func begin() {
        count += 1
    }

    /// Returns true when the last command in a burst of taps finished, which is when
    /// the player's accepted state should be read back.
    mutating func end() -> Bool {
        count -= 1
        return count == 0
    }
}

struct PlaybackState {
    var bundleIdentifier: String
    var audioCaptureBundleIdentifiers: [String] = []
    var isPlaying: Bool = false
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var currentTime: Double = 0
    var duration: Double = 0
    var playbackRate: Double = 1
    var isShuffled: Bool = false
    var repeatMode: RepeatMode = .off
    var lastUpdated: Date = Date.distantPast
    /// Last elapsed time sent by the Now Playing adapter. Diffs omit it when it is unchanged, and
    /// `currentTime` can't stand in for it because that value may be extrapolated.
    var reportedElapsedTime: Double = 0
    var artwork: Data?
    var volume: Double = 0.5
    var isFavorite: Bool = false

    /// Carries the shuffle, repeat and favorite values the UI shows over a state just read
    /// from the player, while a command changing them is still in flight.
    mutating func keepModes(of shown: PlaybackState) {
        isShuffled = shown.isShuffled
        repeatMode = shown.repeatMode
        isFavorite = shown.isFavorite
    }

    var effectiveAudioCaptureBundleIdentifiers: [String] {
        let raw = audioCaptureBundleIdentifiers.isEmpty ? [bundleIdentifier] : audioCaptureBundleIdentifiers
        return raw.normalizedBundleIdentifiers
    }
}

extension PlaybackState {
    /// Playback position at `date`, extrapolated from the last known position.
    func position(at date: Date) -> Double {
        guard isPlaying else { return currentTime }
        return max(0, currentTime + date.timeIntervalSince(lastUpdated) * playbackRate)
    }

    /// Sets the position and its reference date from an adapter update.
    ///
    /// Both must always change together. Some players toggle `playing` dozens of times while
    /// buffering; moving only the position would count the same interval again on every toggle.
    mutating func updatePosition(
        from payload: NowPlayingPayload,
        isDiff: Bool,
        previous: PlaybackState,
        receivedAt now: Date = Date()
    ) {
        reportedElapsedTime = payload.elapsedTime ?? (isDiff ? previous.reportedElapsedTime : 0)

        if !isDiff || payload.elapsedTime != nil || payload.timestamp != nil {
            currentTime = reportedElapsedTime
            lastUpdated = Self.referenceDate(from: payload.timestamp, receivedAt: now)
        } else if payload.playing != nil || payload.playbackRate != nil {
            currentTime = previous.position(at: now)
            lastUpdated = now
        } else {
            currentTime = previous.currentTime
            lastUpdated = previous.lastUpdated
        }
    }

    /// Adapter timestamps are truncated to whole seconds, so for a live update the time it was
    /// received is the more accurate reference.
    private static func referenceDate(from timestamp: String?, receivedAt now: Date) -> Date {
        guard let timestamp, let date = ISO8601DateFormatter().date(from: timestamp) else { return now }
        return (0..<1).contains(now.timeIntervalSince(date)) ? now : date
    }
}

extension Sequence where Element == String {
    var normalizedBundleIdentifiers: [String] {
        var seen = Set<String>()
        return filter { value in
            guard !value.isEmpty, !seen.contains(value) else { return false }
            seen.insert(value)
            return true
        }
    }
}

extension PlaybackState: Equatable {
    static func == (lhs: PlaybackState, rhs: PlaybackState) -> Bool {
        return lhs.bundleIdentifier == rhs.bundleIdentifier
            && lhs.effectiveAudioCaptureBundleIdentifiers == rhs.effectiveAudioCaptureBundleIdentifiers
            && lhs.isPlaying == rhs.isPlaying
            && lhs.title == rhs.title
            && lhs.artist == rhs.artist
            && lhs.album == rhs.album
            && lhs.currentTime == rhs.currentTime
            && lhs.duration == rhs.duration
            && lhs.isShuffled == rhs.isShuffled
            && lhs.repeatMode == rhs.repeatMode
            && lhs.volume == rhs.volume
            && lhs.artwork == rhs.artwork
            && lhs.isFavorite == rhs.isFavorite
    }
}
