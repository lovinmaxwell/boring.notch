//
//  AppUpdateConfigurationTests.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  The updater must stay off unless a build carries a real EdDSA public key
//  and an HTTPS feed (or a feed on this Mac for local update tests).
//

import XCTest
@testable import boringNotch

final class AppUpdateConfigurationTests: XCTestCase {
    private let validKey = Data(repeating: 7, count: 32).base64EncodedString()
    private let feed = "https://github.com/lovinmaxwell/boring.notch/releases/latest/download/appcast.xml"

    func testBuildWithoutKeyLeavesUpdatesOff() {
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: ["SUFeedURL": feed]))
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: ["SUFeedURL": feed, "SUPublicEDKey": ""]))
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: ["SUFeedURL": feed, "SUPublicEDKey": "  \n"]))
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: ["SUFeedURL": feed, "SUPublicEDKey": "$(SPARKLE_PUBLIC_ED_KEY)"]))
    }

    func testKeyThatIsNotAnEd25519PublicKeyLeavesUpdatesOff() {
        let shortKey = Data(repeating: 7, count: 31).base64EncodedString()
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: ["SUFeedURL": feed, "SUPublicEDKey": shortKey]))
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: ["SUFeedURL": feed, "SUPublicEDKey": "not base64"]))
    }

    func testFeedMustBeHTTPSOrThisMac() {
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: ["SUPublicEDKey": validKey]))
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: ["SUPublicEDKey": validKey, "SUFeedURL": ""]))
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: [
            "SUPublicEDKey": validKey, "SUFeedURL": "http://example.com/appcast.xml",
        ]))
        XCTAssertNil(AppUpdateConfiguration(infoDictionary: [
            "SUPublicEDKey": validKey, "SUFeedURL": "file:///tmp/appcast.xml",
        ]))
        XCTAssertNotNil(AppUpdateConfiguration(infoDictionary: [
            "SUPublicEDKey": validKey, "SUFeedURL": "http://127.0.0.1:8765/appcast.xml",
        ]))
    }

    func testKeyAndHTTPSFeedTurnUpdatesOn() throws {
        let configuration = try XCTUnwrap(
            AppUpdateConfiguration(infoDictionary: ["SUPublicEDKey": " \(validKey)\n", "SUFeedURL": feed])
        )
        XCTAssertEqual(configuration.publicEDKey, validKey)
        XCTAssertEqual(configuration.feedURL.absoluteString, feed)
    }

    @MainActor
    func testSourceBuildHasNoKeySoTheUpdaterNeverStarts() {
        let updater = AppUpdater(bundle: .main)
        XCTAssertFalse(updater.isConfigured)
        updater.start()
        XCTAssertFalse(updater.canCheckForUpdates)
        XCTAssertNil(updater.availableUpdate)
    }
}
