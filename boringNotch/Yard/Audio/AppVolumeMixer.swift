//
//  AppVolumeMixer.swift
//  Notchyard
//
//  Per-app volume. Lists the apps playing sound and keeps one route per app whose level is not
//  100%. Everything is restored when a slider goes back to 100%, the app quits, the feature is
//  switched off, the output device goes away, or Notchyard quits.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Combine
import CoreAudio
import Defaults
import Foundation

@MainActor
final class AppVolumeMixer: ObservableObject {
    static let shared = AppVolumeMixer()

    enum Notice: Equatable {
        /// Rerouted apps delivered only silence: System Audio Recording is most likely not
        /// allowed. All apps were restored.
        case noSoundCaptured
        /// An app's sound could not be rerouted; it plays on unchanged.
        case couldNotAdjust(String)
    }

    @Published private(set) var rows: [AppVolumeRow] = []
    @Published private(set) var notice: Notice?

    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    /// How long a new route may deliver only silence, while its app is playing, before the mixer
    /// assumes the permission is missing.
    static let silenceGracePeriod: TimeInterval = 4

    private var settings: [String: AppVolumeSetting] = [:]
    private var sources: [AppAudioSource] = []
    private var activeRouteKeys: Set<String> = []
    private var viewers = 0
    private var refreshTimer: Timer?
    private var permissionConfirmed = false
    private var cancellables = Set<AnyCancellable>()
    private let store: AnyObject?

    private init() {
        if #available(macOS 14.2, *) {
            store = AppVolumeRouteStore()
        } else {
            store = nil
        }
        Defaults.publisher(.appVolumeMixerEnabled, options: [])
            .map(\.newValue)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                MainActor.assumeIsolated { self?.enabledDidChange(enabled) }
            }
            .store(in: &cancellables)
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restoreAllNow() }
        }
    }

    // MARK: - Viewing

    /// The panel or widget is on screen; the list refreshes while anything is viewing it.
    func beginViewing() {
        viewers += 1
        refresh()
        updateTimer()
    }

    func endViewing() {
        viewers = max(0, viewers - 1)
        updateTimer()
    }

    // MARK: - Changes

    func setLevel(_ level: Double, for key: String) {
        guard Defaults[.appVolumeMixerEnabled] else { return }
        settings = AppVolumeMixerModel.updating(settings, key: key, level: level, isMuted: false)
        if notice == .noSoundCaptured { notice = nil }
        apply()
    }

    func toggleMute(for key: String) {
        guard Defaults[.appVolumeMixerEnabled] else { return }
        let muted = settings[key]?.isMuted ?? false
        settings = AppVolumeMixerModel.updating(settings, key: key, isMuted: !muted)
        if notice == .noSoundCaptured { notice = nil }
        apply()
    }

    func resetAll() {
        settings.removeAll()
        apply()
    }

    func dismissNotice() {
        notice = nil
    }

    // MARK: - Refresh

    private func enabledDidChange(_ enabled: Bool) {
        if !enabled {
            settings.removeAll()
            notice = nil
            restoreAllNow()
            rows = []
        } else {
            refresh()
        }
        updateTimer()
    }

    private func refresh() {
        guard Defaults[.appVolumeMixerEnabled], #available(macOS 14.2, *) else {
            sources = []
            rows = []
            return
        }
        sources = AppAudioSourceScanner.scan()
        apply()
    }

    private func apply() {
        guard #available(macOS 14.2, *), let store = store as? AppVolumeRouteStore else { return }
        settings = AppVolumeMixerModel.prunedSettings(settings, liveSources: sources)
        publishRows()
        let desired = AppVolumeMixerModel.desiredRoutes(sources: sources, settings: settings)
        let output = CoreAudioProperty.defaultOutputDevice()
        let outputUID = output == kAudioObjectUnknown ? nil : CoreAudioProperty.string(output, kAudioDevicePropertyDeviceUID)
        let names = Dictionary(sources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        store.apply(desired: outputUID == nil ? [:] : desired, outputDevice: output, outputUID: outputUID ?? "") { [weak self] report in
            Task { @MainActor [weak self] in
                self?.handle(report, names: names)
            }
        }
    }

    @available(macOS 14.2, *)
    private func handle(_ report: AppVolumeRouteStore.Report, names: [String: String]) {
        activeRouteKeys = Set(report.routes.keys)
        if let failed = report.failed.first {
            settings[failed] = nil
            notice = .couldNotAdjust(names[failed] ?? failed)
            publishRows()
        }
        if report.routes.values.contains(where: \.heardSignal) {
            permissionConfirmed = true
        }
        let playing = Set(sources.filter(\.isPlaying).map(\.id))
        let silentTooLong = report.routes.contains { key, status in
            !status.heardSignal && status.age >= Self.silenceGracePeriod && playing.contains(key)
        }
        if !permissionConfirmed, silentTooLong {
            settings.removeAll()
            notice = .noSoundCaptured
            apply()
            return
        }
        updateTimer()
    }

    private func publishRows() {
        let newRows = AppVolumeMixerModel.rows(sources: sources, settings: settings)
        if newRows != rows { rows = newRows }
    }

    private func restoreAllNow() {
        guard #available(macOS 14.2, *), let store = store as? AppVolumeRouteStore else { return }
        store.stopAllNow()
        activeRouteKeys.removeAll()
    }

    /// Refreshes once a second while the list is shown or any app is rerouted: catches apps that
    /// start or stop playing, apps that quit, and output device changes.
    private func updateTimer() {
        let needed = Defaults[.appVolumeMixerEnabled] && (viewers > 0 || !activeRouteKeys.isEmpty || !settings.isEmpty)
        if needed, refreshTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            refreshTimer = timer
        } else if !needed {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
    }
}

/// Owns the routes. Everything happens on one serial queue, so the routes always match the last
/// request no matter how fast a slider moves.
@available(macOS 14.2, *)
final class AppVolumeRouteStore: @unchecked Sendable {
    struct RouteStatus: Sendable {
        let heardSignal: Bool
        let age: TimeInterval
    }

    struct Report: Sendable {
        let routes: [String: RouteStatus]
        let failed: [String]
    }

    private let queue = DispatchQueue(label: "dev.lovinmaxwell.notchyard.appvolume", qos: .userInitiated)
    private var routes: [String: AppVolumeRoute] = [:]

    func apply(
        desired: [String: AppVolumeRouteSpec],
        outputDevice: AudioObjectID,
        outputUID: String,
        completion: @escaping @Sendable (Report) -> Void
    ) {
        queue.async { [self] in
            // A route on another output than the current default is rebuilt.
            for (key, route) in routes where route.outputDevice != outputDevice {
                routes[key] = nil
            }
            let plan = AppVolumeMixerModel.plan(active: routes.mapValues(\.currentSpec), desired: desired)
            for key in plan.stop {
                routes[key] = nil
            }
            for spec in plan.regain {
                routes[spec.key]?.gain = spec.gain
            }
            var failed: [String] = []
            for spec in plan.start {
                do {
                    routes[spec.key] = try AppVolumeRoute(spec: spec, outputDevice: outputDevice, outputDeviceUID: outputUID)
                } catch {
                    NSLog("[AppVolume] Could not reroute \(spec.key): \(error)")
                    failed.append(spec.key)
                }
            }
            completion(Report(
                routes: routes.mapValues { RouteStatus(heardSignal: $0.heardSignal, age: $0.age) },
                failed: failed
            ))
        }
    }

    /// Removes every route before returning (used when Notchyard quits).
    func stopAllNow() {
        queue.sync { routes.removeAll() }
    }
}
