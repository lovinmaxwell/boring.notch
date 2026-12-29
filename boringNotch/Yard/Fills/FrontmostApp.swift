//
//  FrontmostApp.swift
//  Notchyard
//
//  The app in front, for hiding the Now Playing activity while its player is in front.
//

import AppKit
import Defaults

extension Defaults.Keys {
    /// Hide the closed-notch Now Playing activity while the app that plays is the frontmost app.
    static let hideNowPlayingWhenPlayerFrontmost = Key<Bool>("hideNowPlayingWhenPlayerFrontmost", default: false)
}

@MainActor
final class FrontmostAppObserver: ObservableObject {
    static let shared = FrontmostAppObserver()

    @Published private(set) var bundleIdentifier: String?
    private var observer: NSObjectProtocol?

    private init() {
        bundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            MainActor.assumeIsolated {
                let shared = FrontmostAppObserver.shared
                if shared.bundleIdentifier != bundleID { shared.bundleIdentifier = bundleID }
            }
        }
    }

    /// Whether the Now Playing activity steps aside because its player is in front.
    nonisolated static func hidesNowPlaying(enabled: Bool, playerBundleID: String?, frontmostBundleID: String?) -> Bool {
        guard enabled, let playerBundleID, !playerBundleID.isEmpty else { return false }
        return playerBundleID == frontmostBundleID
    }
}
