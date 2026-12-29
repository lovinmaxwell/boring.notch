//
//  AudioYardDefaults.swift
//  Notchyard
//
//  Settings for per-app volume and the Apple Music "Playing next" list.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Defaults
import Foundation

extension Defaults.Keys {
    /// Per-app volume: a slider and mute button for each app playing sound. Off by default; it
    /// needs System Audio Recording.
    static let appVolumeMixerEnabled = Key<Bool>("appVolumeMixerEnabled", default: false)
    /// Read Apple Music's "Playing Next" list through Accessibility (done by the helper).
    /// Off by default.
    static let appleMusicPlayingNextEnabled = Key<Bool>("appleMusicPlayingNextEnabled", default: false)
}
