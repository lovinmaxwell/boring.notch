//
//  HelperAppData.swift
//  BoringNotchXPCHelper
//
//  The app's own Library folder, as seen from the helper: inside the app's sandbox
//  container when it has one, else the user's Library.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

enum HelperAppData {
    /// The bundle id of the app that embeds this helper.
    static var appBundleIdentifier: String {
        let appURL = Bundle.main.bundleURL      // …/Notchyard.app/Contents/XPCServices/Helper.xpc
            .deletingLastPathComponent()        // XPCServices
            .deletingLastPathComponent()        // Contents
            .deletingLastPathComponent()        // Notchyard.app
        return Bundle(url: appURL)?.bundleIdentifier ?? XPCPeerRequirement.appIdentifier
    }

    /// `Library/<name>` of the app: in its container when it has one.
    static func library(_ name: String) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let container = home.appendingPathComponent("Library/Containers/\(appBundleIdentifier)/Data", isDirectory: true)
        let base = FileManager.default.fileExists(atPath: container.path) ? container : home
        return base.appendingPathComponent("Library", isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }
}
