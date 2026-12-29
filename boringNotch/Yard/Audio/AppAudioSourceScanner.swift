//
//  AppAudioSourceScanner.swift
//  Notchyard
//
//  Lists the apps that have sound open in Core Audio, grouped by app.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import CoreAudio
import Darwin
import Foundation

@available(macOS 14.2, *)
@MainActor
enum AppAudioSourceScanner {
    static func scan() -> [AppAudioSource] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let processes: [AppAudioGrouping.Process] = CoreAudioProperty
            .objectList(system, kAudioHardwarePropertyProcessObjectList)
            .compactMap { object in
                guard let pid = CoreAudioProperty.pid(object) else { return nil }
                return AppAudioGrouping.Process(
                    objectID: object,
                    pid: pid,
                    isRunningOutput: CoreAudioProperty.uint32(object, kAudioProcessPropertyIsRunningOutput) == 1,
                    outputDevices: CoreAudioProperty.objectList(object, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
                )
            }
        let ownPID = getpid()
        let ownBundlePath = Bundle.main.bundleURL.standardizedFileURL.path
        var cache: [pid_t: AppAudioGrouping.Owner?] = [:]
        return AppAudioGrouping.sources(
            from: processes,
            defaultOutput: CoreAudioProperty.defaultOutputDevice()
        ) { process in
            if let cached = cache[process.pid] { return cached }
            let resolved = owner(of: process, ownPID: ownPID, ownBundlePath: ownBundlePath)
            cache[process.pid] = resolved
            return resolved
        }
    }

    private static func owner(of process: AppAudioGrouping.Process, ownPID: pid_t, ownBundlePath: String) -> AppAudioGrouping.Owner? {
        guard process.pid != ownPID else { return nil }
        let executable = executablePath(forPID: process.pid)
        if let executable, executable.hasPrefix(ownBundlePath + "/") { return nil }

        // Helpers nested in an app bundle (browser renderers, Electron helpers) count as the app.
        let processBundle = NSRunningApplication(processIdentifier: process.pid)?.bundleURL?.standardizedFileURL.path
        if let path = processBundle ?? executable,
           let outerPath = AppAudioGrouping.outermostAppBundlePath(containing: path),
           outerPath != processBundle,
           let app = runningApplication(atBundlePath: outerPath),
           let owner = owner(for: app) {
            return owner
        }
        if let app = NSRunningApplication(processIdentifier: process.pid),
           app.activationPolicy != .prohibited,
           let owner = owner(for: app) {
            return owner
        }
        let bundleID = CoreAudioProperty.string(process.objectID, kAudioProcessPropertyBundleID)
        if AppAudioGrouping.isSharedWebContent(bundleIdentifier: bundleID) {
            let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
            return AppAudioGrouping.Owner(
                key: AppAudioGrouping.sharedWebContentKey,
                name: String(localized: "Safari & web pages", comment: "Per-app volume row for sound from Safari and web views in other apps"),
                iconPath: safari?.path
            )
        }
        return nil
    }

    private static func runningApplication(atBundlePath path: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL.path == path }
    }

    private static func owner(for app: NSRunningApplication) -> AppAudioGrouping.Owner? {
        guard let bundleURL = app.bundleURL, bundleURL.pathExtension == "app" else { return nil }
        let key = app.bundleIdentifier ?? bundleURL.standardizedFileURL.path
        let name = app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
        return AppAudioGrouping.Owner(key: key, name: name, iconPath: bundleURL.path)
    }

    private static func executablePath(forPID pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).standardizedFileURL.path
    }
}
