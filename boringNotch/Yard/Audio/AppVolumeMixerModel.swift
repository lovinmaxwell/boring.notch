//
//  AppVolumeMixerModel.swift
//  Notchyard
//
//  The pure state of per-app volume: which apps are playing, the level picked for each, and which
//  apps need their sound rerouted. An app at 100% and not muted is never touched.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreAudio
import Foundation

/// The level picked for one app. Kept only while it differs from 100% and unmuted.
struct AppVolumeSetting: Equatable, Sendable {
    /// Slider position, 0...1 (1 = the app's own volume).
    var level: Double
    var isMuted: Bool

    static let passthrough = AppVolumeSetting(level: 1, isMuted: false)

    var isPassthrough: Bool { !isMuted && level >= 1 }
}

enum AppVolumeGain {
    /// Slider positions this close to the top snap to 100%, so dragging back up restores the app.
    static let snapToFullThreshold = 0.98

    static func clampedLevel(_ level: Double) -> Double {
        guard level.isFinite else { return 1 }
        let clamped = min(1, max(0, level))
        return clamped >= snapToFullThreshold ? 1 : clamped
    }

    /// Linear amplitude for a slider position. The square gives the slider an even feel by ear:
    /// 50% is about -12 dB, 10% is -40 dB.
    static func amplitude(for setting: AppVolumeSetting) -> Float {
        guard !setting.isMuted else { return 0 }
        let level = clampedLevel(setting.level)
        return Float(level * level)
    }
}

/// One app producing (or holding) sound: the processes that make up the app, grouped.
struct AppAudioSource: Identifiable, Equatable, Sendable {
    /// Stable for the app's lifetime: its bundle identifier, or a fixed key for shared web content.
    let id: String
    let name: String
    /// The app's bundle path, for its icon.
    let iconPath: String?
    /// Core Audio process objects belonging to the app, sorted.
    let processObjects: [AudioObjectID]
    /// Whether any of its processes is playing sound right now.
    let isPlaying: Bool
    /// Whether its sound goes to an output other than the current default one. Such apps are
    /// listed but cannot be adjusted (the level is applied on the default output).
    let usesOtherOutput: Bool
}

struct AppVolumeRow: Identifiable, Equatable, Sendable {
    let source: AppAudioSource
    let setting: AppVolumeSetting

    var id: String { source.id }
    var isAdjustable: Bool { !source.usesOtherOutput }
}

/// What one rerouted app needs: its processes and the gain to play them at.
struct AppVolumeRouteSpec: Equatable, Sendable {
    let key: String
    let processObjects: [AudioObjectID]
    let gain: Float
}

struct AppVolumeRoutePlan: Equatable, Sendable {
    /// Routes to tear down (the app goes back to playing on its own).
    var stop: Set<String> = []
    /// Routes to build (after the stops). A route whose processes changed is stopped and rebuilt.
    var start: [AppVolumeRouteSpec] = []
    /// Routes that stay and only change gain.
    var regain: [AppVolumeRouteSpec] = []

    var isEmpty: Bool { stop.isEmpty && start.isEmpty && regain.isEmpty }
}

enum AppVolumeMixerModel {
    /// Drops settings of apps that are gone and settings back at 100%.
    static func prunedSettings(_ settings: [String: AppVolumeSetting], liveSources: [AppAudioSource]) -> [String: AppVolumeSetting] {
        let live = Set(liveSources.map(\.id))
        return settings.filter { live.contains($0.key) && !$0.value.isPassthrough }
    }

    /// Applies a slider or mute change; returns the new settings.
    static func updating(_ settings: [String: AppVolumeSetting], key: String, level: Double? = nil, isMuted: Bool? = nil) -> [String: AppVolumeSetting] {
        var setting = settings[key] ?? .passthrough
        if let level { setting.level = AppVolumeGain.clampedLevel(level) }
        if let isMuted { setting.isMuted = isMuted }
        var result = settings
        result[key] = setting.isPassthrough ? nil : setting
        return result
    }

    /// Routes needed for the current settings. Apps on another output are never rerouted.
    static func desiredRoutes(sources: [AppAudioSource], settings: [String: AppVolumeSetting]) -> [String: AppVolumeRouteSpec] {
        var result: [String: AppVolumeRouteSpec] = [:]
        for source in sources where !source.usesOtherOutput && !source.processObjects.isEmpty {
            guard let setting = settings[source.id], !setting.isPassthrough else { continue }
            result[source.id] = AppVolumeRouteSpec(
                key: source.id,
                processObjects: source.processObjects,
                gain: AppVolumeGain.amplitude(for: setting)
            )
        }
        return result
    }

    /// `active` maps each live route to the processes it taps and its gain.
    static func plan(active: [String: AppVolumeRouteSpec], desired: [String: AppVolumeRouteSpec]) -> AppVolumeRoutePlan {
        var plan = AppVolumeRoutePlan()
        for (key, current) in active {
            guard let wanted = desired[key] else {
                plan.stop.insert(key)
                continue
            }
            if wanted.processObjects != current.processObjects {
                plan.stop.insert(key)
                plan.start.append(wanted)
            } else if wanted.gain != current.gain {
                plan.regain.append(wanted)
            }
        }
        for (key, wanted) in desired where active[key] == nil {
            plan.start.append(wanted)
        }
        plan.start.sort { $0.key < $1.key }
        plan.regain.sort { $0.key < $1.key }
        return plan
    }

    /// Apps playing now, plus apps holding a level while paused, by name.
    static func rows(sources: [AppAudioSource], settings: [String: AppVolumeSetting]) -> [AppVolumeRow] {
        sources
            .filter { $0.isPlaying || settings[$0.id] != nil }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { AppVolumeRow(source: $0, setting: settings[$0.id] ?? .passthrough) }
    }
}

/// Groups Core Audio processes into apps (a browser's helpers belong to the browser).
enum AppAudioGrouping {
    struct Process: Equatable, Sendable {
        let objectID: AudioObjectID
        let pid: pid_t
        let isRunningOutput: Bool
        /// Output devices the process plays on (empty when unknown).
        let outputDevices: [AudioObjectID]
    }

    struct Owner: Equatable, Sendable {
        let key: String
        let name: String
        let iconPath: String?
    }

    static func sources(
        from processes: [Process],
        defaultOutput: AudioObjectID,
        owner: (Process) -> Owner?
    ) -> [AppAudioSource] {
        var grouped: [String: (owner: Owner, processes: [Process])] = [:]
        var order: [String] = []
        for process in processes {
            guard let owner = owner(process) else { continue }
            if grouped[owner.key] == nil {
                grouped[owner.key] = (owner, [])
                order.append(owner.key)
            }
            grouped[owner.key]?.processes.append(process)
        }
        return order.compactMap { key in
            guard let group = grouped[key] else { return nil }
            let playing = group.processes.filter(\.isRunningOutput)
            let devices = Set(playing.flatMap(\.outputDevices))
            let otherOutput = defaultOutput != kAudioObjectUnknown && !devices.isEmpty && !devices.contains(defaultOutput)
            return AppAudioSource(
                id: key,
                name: group.owner.name,
                iconPath: group.owner.iconPath,
                processObjects: group.processes.map(\.objectID).sorted(),
                isPlaying: !playing.isEmpty,
                usesOtherOutput: otherOutput
            )
        }
    }

    /// The `.app` bundle that contains an executable path (the outermost one, so helpers inside
    /// an app's Frameworks resolve to the app).
    static func outermostAppBundlePath(containing executablePath: String) -> String? {
        let components = executablePath.split(separator: "/")
        guard let appIndex = components.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return "/" + components[...appIndex].joined(separator: "/")
    }

    /// WebKit renders Safari's and other apps' web audio in one shared process.
    static func isSharedWebContent(bundleIdentifier: String?) -> Bool {
        bundleIdentifier?.lowercased().hasPrefix("com.apple.webkit.") == true
    }

    static let sharedWebContentKey = "com.apple.WebKit"
}
