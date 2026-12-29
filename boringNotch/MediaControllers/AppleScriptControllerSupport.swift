//
//  AppleScriptControllerSupport.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Shared scaffolding for AppleScript-driven media controllers.
//

import AppKit
import Foundation

/// The "tell application X to command" shape and distributed player-info
/// observation that AppleMusicController and SpotifyController previously
/// copy-pasted between each other.
enum AppleScriptControllerSupport {
    static func executeCommand(_ command: String, appName: String) async {
        let script = "tell application \"\(appName)\" to \(command)"
        try? await AppleScriptHelper.executeVoid(script)
    }

    /// Streams player-info notifications from DistributedNotificationCenter
    /// and cancels the underlying observer when the stream terminates.
    static func playerInfoNotifications(named name: String) -> AsyncStream<Void> {
        AsyncStream { continuation in
            let observerTask = Task {
                let notifications = DistributedNotificationCenter.default().notifications(
                    named: NSNotification.Name(name)
                )
                for await _ in notifications {
                    continuation.yield()
                }
            }
            continuation.onTermination = { _ in observerTask.cancel() }
        }
    }
}

/// Players whose shuffle, repeat and favorite state is read and set through AppleScript.
///
/// Their scripting interface is the source of truth for these modes in every music
/// source: Music keeps shuffling after a track change while its Now Playing info can
/// report shuffle off, and neither app acts on MediaRemote's shuffle and repeat commands.
enum ScriptablePlayer: Equatable {
    case appleMusic
    case spotify

    init?(bundleIdentifier: String) {
        switch bundleIdentifier {
        case MediaAppBundleID.appleMusic: self = .appleMusic
        case MediaAppBundleID.spotify: self = .spotify
        default: return nil
        }
    }

    var bundleIdentifier: String {
        switch self {
        case .appleMusic: MediaAppBundleID.appleMusic
        case .spotify: MediaAppBundleID.spotify
        }
    }

    var appName: String {
        switch self {
        case .appleMusic: "Music"
        case .spotify: "Spotify"
        }
    }

    var supportsFavorite: Bool { self == .appleMusic }

    /// Spotify's scripting dictionary has only an on/off `repeating` flag, so repeat one
    /// can't be set or told apart from repeat all there; Music has all three modes.
    func repeatMode(after mode: RepeatMode) -> RepeatMode {
        switch self {
        case .appleMusic: mode.next
        case .spotify: mode == .off ? .all : .off
        }
    }

    /// Commands name the target value, so a burst of taps ends in the last tapped state
    /// whatever order the player receives them in.
    func shuffleCommand(_ enabled: Bool) -> String {
        switch self {
        case .appleMusic: "set shuffle enabled to \(enabled)"
        case .spotify: "set shuffling to \(enabled)"
        }
    }

    func repeatCommand(_ mode: RepeatMode) -> String {
        switch self {
        case .appleMusic:
            let name = switch mode {
            case .off: "off"
            case .one: "one"
            case .all: "all"
            }
            return "set song repeat to \(name)"
        case .spotify:
            return "set repeating to \(mode != .off)"
        }
    }

    func favoriteCommand(_ favorite: Bool) -> String {
        "set favorited of current track to \(favorite)"
    }

    func send(_ command: String) async {
        await AppleScriptControllerSupport.executeCommand(command, appName: appName)
    }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// Returns `{favorite, shuffle, repeat}`; a value that can't be read is `missing value`.
    var modesScript: String {
        switch self {
        case .appleMusic:
            """
            tell application "Music"
                set favoriteState to missing value
                set shuffleState to missing value
                set repeatValue to missing value
                try
                    set shuffleState to shuffle enabled
                end try
                try
                    set repeatState to song repeat
                    if repeatState is off then
                        set repeatValue to 1
                    else if repeatState is one then
                        set repeatValue to 2
                    else if repeatState is all then
                        set repeatValue to 3
                    end if
                end try
                try
                    set favoriteState to favorited of current track
                end try
                return {favoriteState, shuffleState, repeatValue}
            end tell
            """
        case .spotify:
            """
            tell application "Spotify"
                set shuffleState to missing value
                set repeatState to missing value
                try
                    set shuffleState to shuffling
                end try
                try
                    set repeatState to repeating
                end try
                return {missing value, shuffleState, repeatState}
            end tell
            """
        }
    }

    /// Applies the result of `modesScript`, keeping any value the player couldn't report.
    func applyModes(_ descriptor: NSAppleEventDescriptor, to state: inout PlaybackState) {
        guard descriptor.numberOfItems >= 3 else { return }
        if supportsFavorite, let favorite = descriptor.atIndex(1)?.optionalBooleanValue {
            state.isFavorite = favorite
        }
        if let shuffled = descriptor.atIndex(2)?.optionalBooleanValue {
            state.isShuffled = shuffled
        }
        switch self {
        case .appleMusic:
            if let value = descriptor.atIndex(3)?.optionalIntValue, let mode = RepeatMode(rawValue: value) {
                state.repeatMode = mode
            }
        case .spotify:
            if let repeating = descriptor.atIndex(3)?.optionalBooleanValue {
                state.repeatMode = repeating ? .all : .off
            }
        }
    }
}

extension NSAppleEventDescriptor {
    /// The boolean a script returned, or nil for `missing value` and other non-booleans.
    var optionalBooleanValue: Bool? {
        switch descriptorType {
        case typeTrue, typeFalse, typeBoolean: booleanValue
        default: nil
        }
    }

    /// The integer a script returned, or nil for `missing value` and other non-integers.
    var optionalIntValue: Int? {
        switch descriptorType {
        case typeSInt16, typeSInt32, typeSInt64: Int(int32Value)
        default: nil
        }
    }
}
