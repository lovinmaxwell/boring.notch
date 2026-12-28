//
//  DistractionBlocklist.swift
//  boringNotch
//
//  Which apps count as a distraction while a Pomodoro focus session runs.
//

import Foundation

/// An app the user wants out of the way while focusing.
struct BlockedApp: Hashable, Identifiable, Sendable {
    let bundleID: String
    var id: String { bundleID }
}

/// The apps to hide during focus sessions, plus the matching rule.
struct DistractionBlocklist: Equatable, Sendable {
    var apps: Set<BlockedApp>
    var blockApps: Bool

    init(apps: Set<BlockedApp> = [], blockApps: Bool = false) {
        self.apps = apps
        self.blockApps = blockApps
    }

    var isEmpty: Bool {
        !blockApps || apps.isEmpty
    }

    /// Whether an app that just came to the front should be pushed back.
    ///
    /// Browsers are never hidden even if listed: hiding the whole browser
    /// because of one tab takes away a tool the user is likely working in.
    func shouldBlockApp(bundleID: String) -> Bool {
        guard blockApps else { return false }
        let normalized = normalizeBundleIdentifier(bundleID)
        guard !Self.isBrowser(normalized) else { return false }
        return apps.contains(BlockedApp(bundleID: normalized))
    }

    static func isBrowser(_ bundleID: String) -> Bool {
        browserBundleIDs.contains(bundleID.lowercased())
    }

    /// Matched case-insensitively against a normalized bundle ID.
    static let browserBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.microsoft.edgemac",
        "com.brave.browser",
        "company.thebrowser.browser",
        "org.mozilla.firefox",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera"
    ]

    /// One-tap suggestions offered in settings.
    static let suggestedApps: [BlockedApp] = [
        BlockedApp(bundleID: "com.hnc.Discord"),
        BlockedApp(bundleID: "com.tinyspeck.slackmacgap"),
        BlockedApp(bundleID: "ru.keepcoder.Telegram"),
        BlockedApp(bundleID: "net.whatsapp.WhatsApp"),
        BlockedApp(bundleID: "com.apple.MobileSMS"),
        BlockedApp(bundleID: "com.valvesoftware.steam")
    ]
}
