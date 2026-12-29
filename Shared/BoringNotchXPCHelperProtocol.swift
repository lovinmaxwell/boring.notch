//
//  BoringNotchXPCHelperProtocol.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import Foundation

enum BoringNotchAppBundleNames {
    static let legacy = "boringNotch.app"
    static let current = "Notchyard.app"
}

/// Read-only hardware readings for the Stats tab that the sandboxed app cannot
/// take itself (SMC needs an IOKit user client).
struct BNSystemMetricSelection: OptionSet, Sendable {
    let rawValue: Int

    static let gpu = BNSystemMetricSelection(rawValue: 1 << 0)
    static let cpuTemperature = BNSystemMetricSelection(rawValue: 1 << 1)
}

struct BNSystemMetricPayload: Codable, Sendable, Equatable {
    let gpuUsagePercent: Double?
    let cpuTemperatureCelsius: Double?
}

@objc protocol BoringNotchXPCHelperLunarListener {
    func lunarEventDidUpdate(_ event: BNLunarBrightnessEvent)
    func lunarStreamDidStop(_ reason: String?)
}

@objc(BNLunarBrightnessEvent)
final class BNLunarBrightnessEvent: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }

    let brightness: Double
    let display: Int

    init(brightness: Double, display: Int) {
        self.brightness = brightness
        self.display = display
        super.init()
    }

    required init?(coder: NSCoder) {
        brightness = coder.decodeDouble(forKey: "brightness")
        display = coder.decodeInteger(forKey: "display")
        super.init()
    }

    func encode(with coder: NSCoder) {
        coder.encode(brightness, forKey: "brightness")
        coder.encode(display, forKey: "display")
    }
}

@objc protocol BoringNotchXPCHelperProtocol: BoringNotchXPCAgentsProtocol, BoringNotchXPCMusicQueueProtocol, BoringNotchXPCHelperTerminalProtocol, BoringNotchXPCHelperShortcutsProtocol, BoringNotchXPCVideoToolsProtocol {
    func readMenuBar(on display: CGRect, menuOwner: Int32, with reply: @escaping (_ items: [NSNumber]?, _ overflow: [NSNumber]?, _ menus: [NSNumber]) -> Void)
    func systemMetrics(_ requestedMetrics: Int, with reply: @escaping (Data) -> Void)
    func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void)
    func migrateLegacyAppBundle(from sourcePath: String, to destinationPath: String, with reply: @escaping (Bool) -> Void)
    /// Kills this user's orphaned adapters of the host app; takes no input.
    func terminateOrphanedNowPlayingAdapters(with reply: @escaping (Int) -> Void)
    func requestAccessibilityAuthorization()
    func ensureAccessibilityAuthorization(_ promptIfNeeded: Bool, with reply: @escaping (Bool) -> Void)
    func currentKeyboardBrightness(with reply: @escaping (NSNumber?) -> Void)
    func setKeyboardBrightness(_ value: Float, with reply: @escaping (Bool) -> Void)
    // Screen brightness access (performed by the helper)
    // Probes read/write capability with a same-value write; call only when control is enabled.
    func displayIDForBrightness(with reply: @escaping (NSNumber?) -> Void)
    func currentScreenBrightness(
        forDisplayID displayID: NSNumber, with reply: @escaping (NSNumber?, NSNumber?) -> Void)
    func setScreenBrightness(
        _ value: Float, forDisplayID displayID: NSNumber,
        with reply: @escaping (NSNumber?, NSNumber?) -> Void)
    /// Replies the display ID and authoritative resulting brightness.
    func adjustScreenBrightness(
        by value: Float, forDisplayID displayID: NSNumber,
        with reply: @escaping (NSNumber?, NSNumber?) -> Void)
    // Lunar brightness events (performed by the helper)
    func isLunarAvailable(with reply: @escaping (Bool) -> Void)
    func startLunarEventStream(with reply: @escaping (Bool) -> Void)
    func stopLunarEventStream()
    func setLunarOSDHidden(_ hide: Bool, with reply: @escaping (Bool) -> Void)
    // Clipboard history: press ⌘V in the frontmost app (needs Accessibility)
    func postPasteKeystroke(with reply: @escaping (Bool) -> Void)
    func startNotificationWatching(with reply: @escaping (Bool) -> Void)
    func stopNotificationWatching()
    func setNotificationFilter(_ bundleIDs: [String], allApps: Bool)
    // Browser tabs via Accessibility (performed by the helper)
    func activateBrowserTab(_ bundleIdentifier: String, matching title: String, raise: Bool, with reply: @escaping (Bool) -> Void)
    func listAudioTabs(_ bundleIdentifier: String, with reply: @escaping (Data) -> Void)
    func toggleBrowserTabPlayback(_ bundleIdentifier: String, matching title: String, with reply: @escaping (Int) -> Void)
    // External display brightness over DDC/CI.
    func externalDisplayBrightness(_ displayID: UInt32, with reply: @escaping (NSNumber?) -> Void)
    func setExternalDisplayBrightness(_ value: Float, displayID: UInt32, with reply: @escaping (Bool) -> Void)
}

@objc protocol BoringNotchXPCHelperDelegate {
    func notificationDidAppear(_ payload: [String: String])
}

@objc protocol BoringNotchXPCAppDelegate: BoringNotchXPCHelperLunarListener, BoringNotchXPCHelperDelegate, BoringNotchXPCAppTerminalListener, BoringNotchXPCVideoToolsListener {}
