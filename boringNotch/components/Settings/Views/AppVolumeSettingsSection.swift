//
//  AppVolumeSettingsSection.swift
//  Notchyard
//
//  Media settings for per-app volume and Apple Music's "Playing Next" list.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Defaults
import SwiftUI

struct AppVolumeSettingsSection: View {
    @Default(.appVolumeMixerEnabled) private var isEnabled
    @State private var permissionRefused = false

    var body: some View {
        Section {
            Defaults.Toggle(key: .appVolumeMixerEnabled) {
                Text("Per-app volume")
            }
            .disabled(!AppVolumeMixer.isSupported)
            .settingsSearchAnchor(MediaSettingsView.SearchKey.appVolume)
            .onChange(of: isEnabled) { _, enabled in
                permissionRefused = false
                // The real-time spectrum already asked for the same permission; probing again
                // would restart its capture for nothing.
                guard enabled, !Defaults[.realtimeAudioWaveform] else { return }
                Task { @MainActor in
                    permissionRefused = !(await AudioCaptureManager.shared.requestAudioCapturePermission())
                }
            }
            if permissionRefused {
                Label("macOS didn't allow System Audio Recording. Turn on Notchyard under Privacy & Security › Screen & System Audio Recording.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Button("Open System Settings") { AppVolumePermission.openSystemSettings() }
            }
        } header: {
            Text("App Volume")
        } footer: {
            Text(AppVolumeMixer.isSupported
                 ? "Adds an App Volume control to the player and an App Volume widget, with a slider and a mute button for each app playing sound. To change an app's level, Notchyard captures that app's sound with System Audio Recording (macOS asks once), silences the original, and plays it back at the level you pick. The sound stays on this Mac and is never recorded or saved. An app plays on its own again when its slider goes back to 100%, when it quits, or when Notchyard quits. Apps playing on a different output than the current one can't be adjusted. Add the App volume control under Media controls."
                 : "Per-app volume needs macOS 14.2 or later.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct AppleMusicPlayingNextSettingsSection: View {
    @Default(.appleMusicPlayingNextEnabled) private var isEnabled

    var body: some View {
        Section {
            Defaults.Toggle(key: .appleMusicPlayingNextEnabled) {
                Text("Show Apple Music's Playing Next list")
            }
            .settingsSearchAnchor(MediaSettingsView.SearchKey.appleMusicPlayingNext)
            .onChange(of: isEnabled) { _, enabled in
                guard enabled else { return }
                Task { _ = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true) }
            }
        } header: {
            Text("Apple Music Playing Next")
        } footer: {
            Text("While Music is playing, the Up next control lists the songs in Music's Playing Next panel. Notchyard reads only the song titles and artists from that panel through Accessibility, and only while the list is open in the notch. The panel must be open in the Music window. This reads Music's window layout, so it may stop working after a Music update or with some system languages; when it can't read the list it says so instead of guessing. Add the Up next control under Media controls.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
