//
//  FillsMediaVisibilityTests.swift
//  Notchyard
//

import XCTest
@testable import boringNotch

final class FrontmostPlayerTests: XCTestCase {
    func testHidesOnlyWhenEnabledAndThePlayerIsInFront() {
        XCTAssertTrue(FrontmostAppObserver.hidesNowPlaying(enabled: true, playerBundleID: "com.spotify.client", frontmostBundleID: "com.spotify.client"))
        XCTAssertFalse(FrontmostAppObserver.hidesNowPlaying(enabled: false, playerBundleID: "com.spotify.client", frontmostBundleID: "com.spotify.client"))
        XCTAssertFalse(FrontmostAppObserver.hidesNowPlaying(enabled: true, playerBundleID: "com.spotify.client", frontmostBundleID: "com.apple.finder"))
    }

    func testNoPlayerNeverHides() {
        XCTAssertFalse(FrontmostAppObserver.hidesNowPlaying(enabled: true, playerBundleID: nil, frontmostBundleID: nil))
        XCTAssertFalse(FrontmostAppObserver.hidesNowPlaying(enabled: true, playerBundleID: "", frontmostBundleID: ""))
    }
}

final class NotchAudioVisibilityTests: XCTestCase {
    func testAllHiddenNeedsAtLeastOneNotch() {
        XCTAssertFalse(NotchAudioVisibility.allHidden([]))
        XCTAssertTrue(NotchAudioVisibility.allHidden([true, true]))
        XCTAssertFalse(NotchAudioVisibility.allHidden([true, false]))
    }

    func testCaptureNeedsTheSettingPlaybackAndAVisibleNotch() {
        XCTAssertTrue(NotchAudioVisibility.shouldCapture(enabled: true, isPlaying: true, allNotchesHidden: false))
        XCTAssertFalse(NotchAudioVisibility.shouldCapture(enabled: false, isPlaying: true, allNotchesHidden: false))
        XCTAssertFalse(NotchAudioVisibility.shouldCapture(enabled: true, isPlaying: false, allNotchesHidden: false))
        XCTAssertFalse(NotchAudioVisibility.shouldCapture(enabled: true, isPlaying: true, allNotchesHidden: true))
    }

    @MainActor
    func testReportsTrackEachNotch() {
        let visibility = NotchAudioVisibility.shared
        let firstNotch = NSObject(), secondNotch = NSObject()
        let first = ObjectIdentifier(firstNotch)
        let second = ObjectIdentifier(secondNotch)
        defer {
            visibility.remove(first)
            visibility.remove(second)
            withExtendedLifetime((firstNotch, secondNotch)) {}
        }
        visibility.report(first, hidden: true)
        visibility.report(second, hidden: false)
        XCTAssertFalse(visibility.allNotchesHidden)
        visibility.report(second, hidden: true)
        // Other notches (the app's own windows in the test host) may also report, so only
        // check that a visible notch keeps capture running.
        visibility.report(second, hidden: false)
        XCTAssertFalse(visibility.allNotchesHidden)
    }
}
