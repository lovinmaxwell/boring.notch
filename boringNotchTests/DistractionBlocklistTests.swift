//
//  DistractionBlocklistTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class DistractionBlocklistTests: XCTestCase {

    func testBlocksListedAppsIncludingHelperProcesses() {
        let list = DistractionBlocklist(apps: [BlockedApp(bundleID: "com.hnc.Discord")], blockApps: true)

        XCTAssertTrue(list.shouldBlockApp(bundleID: "com.hnc.Discord"))
        XCTAssertTrue(list.shouldBlockApp(bundleID: "com.hnc.Discord.helper"), "helper processes resolve to the parent")
        XCTAssertFalse(list.shouldBlockApp(bundleID: "com.apple.finder"))
    }

    /// Hiding the whole browser because of one tab takes away the user's browser.
    func testBrowsersAreNeverHiddenAsApps() {
        let list = DistractionBlocklist(
            apps: [BlockedApp(bundleID: "com.apple.Safari"), BlockedApp(bundleID: "com.google.Chrome")],
            blockApps: true
        )

        XCTAssertFalse(list.shouldBlockApp(bundleID: "com.apple.Safari"))
        XCTAssertFalse(list.shouldBlockApp(bundleID: "com.google.Chrome"))
        XCTAssertFalse(list.shouldBlockApp(bundleID: "com.apple.WebKit.WebContent"), "nor a web content process")
    }

    func testSwitchGatesTheAppRule() {
        var list = DistractionBlocklist(apps: [BlockedApp(bundleID: "com.hnc.Discord")], blockApps: true)
        XCTAssertTrue(list.shouldBlockApp(bundleID: "com.hnc.Discord"))

        list.blockApps = false
        XCTAssertFalse(list.shouldBlockApp(bundleID: "com.hnc.Discord"))
    }

    /// `isEmpty` is what keeps the blocker from arming with nothing to do.
    func testIsEmptyWhenThereIsNothingToEnforce() {
        XCTAssertTrue(DistractionBlocklist().isEmpty)
        XCTAssertTrue(DistractionBlocklist(apps: [BlockedApp(bundleID: "x")], blockApps: false).isEmpty)
        XCTAssertTrue(DistractionBlocklist(apps: [], blockApps: true).isEmpty)
        XCTAssertFalse(DistractionBlocklist(apps: [BlockedApp(bundleID: "x")], blockApps: true).isEmpty)
    }

    func testNoSuggestedAppIsABrowser() {
        for app in DistractionBlocklist.suggestedApps {
            XCTAssertFalse(
                DistractionBlocklist.isBrowser(app.bundleID),
                "\(app.bundleID) would be silently ignored by the app rule"
            )
        }
    }
}
