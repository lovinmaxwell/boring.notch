//
//  NotchAudioVisibility.swift
//  Notchyard
//
//  Tells real-time audio capture when no notch can show it: every notch is closed and
//  hidden by a full-screen app. Capture pauses then and resumes when a notch shows again.
//

import Combine
import Foundation

@MainActor
final class NotchAudioVisibility: ObservableObject {
    static let shared = NotchAudioVisibility()

    /// Every notch is closed and hidden by a full-screen app, so nothing draws captured audio.
    @Published private(set) var allNotchesHidden = false
    private var hiddenByNotch: [ObjectIdentifier: Bool] = [:]

    func report(_ notch: ObjectIdentifier, hidden: Bool) {
        hiddenByNotch[notch] = hidden
        update()
    }

    func remove(_ notch: ObjectIdentifier) {
        guard hiddenByNotch.removeValue(forKey: notch) != nil else { return }
        update()
    }

    private func update() {
        let hidden = Self.allHidden(Array(hiddenByNotch.values))
        if allNotchesHidden != hidden { allNotchesHidden = hidden }
    }

    /// No notch at all counts as visible, so capture is never paused by a missing window.
    nonisolated static func allHidden(_ states: [Bool]) -> Bool {
        !states.isEmpty && states.allSatisfy { $0 }
    }

    /// Whether real-time capture runs: the user switched it on, music plays and a notch can show it.
    nonisolated static func shouldCapture(enabled: Bool, isPlaying: Bool, allNotchesHidden: Bool) -> Bool {
        enabled && isPlaying && !allNotchesHidden
    }
}
