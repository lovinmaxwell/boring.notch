//
//  NotchUIEventTests.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Smoke tests for the seams introduced during the architecture remediation.
//

import XCTest
import Combine
import SwiftUI
@testable import boringNotch

final class NotchUIEventTests: XCTestCase {

    private var cancellables: Set<AnyCancellable> = []

    override func tearDown() {
        cancellables.removeAll()
        super.tearDown()
    }

    /// Managers publish; the presenter subscribes — the seam that replaced
    /// direct manager->coordinator calls. This is the contract.
    func testSneakPeekEventDeliversPayload() {
        let expectation = expectation(description: "event delivered")
        NotchUIEventBus.events
            .sink { event in
                guard case .sneakPeek(let type, let value, let icon, _, let uuid, _, _) = event else {
                    XCTFail("unexpected event")
                    return
                }
                XCTAssertEqual(type, .volume)
                XCTAssertEqual(value, 0.5, accuracy: 0.0001)
                XCTAssertEqual(icon, "speaker.wave.2")
                XCTAssertNil(uuid)
                expectation.fulfill()
            }
            .store(in: &cancellables)

        NotchUIEventBus.events.send(.sneakPeek(type: .volume, value: 0.5, icon: "speaker.wave.2"))
        waitForExpectations(timeout: 1.0)
    }

    func testExpandingViewEventDeliversType() {
        let expectation = expectation(description: "expanding event delivered")
        NotchUIEventBus.events
            .sink { event in
                guard case .expandingView(let type) = event else {
                    XCTFail("unexpected event")
                    return
                }
                XCTAssertEqual(type, .battery)
                expectation.fulfill()
            }
            .store(in: &cancellables)

        NotchUIEventBus.events.send(.expandingView(type: .battery))
        waitForExpectations(timeout: 1.0)
    }

    @MainActor
    func testCoordinatorGatePreservesMusicEventWhenOSDReplacementIsDisabled() {
        let expectation = expectation(description: "music event accepted")
        NotchUIEventBus.events
            .sink { event in
                guard case .sneakPeek(let type, _, _, _, _, _, let provider) = event,
                      BoringViewCoordinator.shouldPresentSneakPeek(
                        type: type, provider: provider, mode: .off,
                        volumeSource: .builtin, brightnessSource: .builtin)
                else { return }
                XCTAssertEqual(type, .music)
                expectation.fulfill()
            }
            .store(in: &cancellables)

        NotchUIEventBus.events.send(.sneakPeek(type: .music, value: 0))
        waitForExpectations(timeout: 1.0)
        XCTAssertFalse(BoringViewCoordinator.shouldPresentSneakPeek(
            type: .volume, provider: .builtin, mode: .off,
            volumeSource: .builtin, brightnessSource: .builtin))
        for type: SneakContentType in [.mic, .battery, .download] {
            XCTAssertFalse(BoringViewCoordinator.shouldPresentSneakPeek(
                type: type, provider: nil, mode: .off,
                volumeSource: .builtin, brightnessSource: .builtin))
        }
    }

    /// Keep both mirrors built-in level changes even when a third-party source
    /// is still selected for the replacement, and nothing else.
    @MainActor
    func testKeepBothPresentsOnlyBuiltInLevelChanges() {
        XCTAssertTrue(BoringViewCoordinator.shouldPresentSneakPeek(
            type: .volume, provider: .builtin, mode: .keepBoth,
            volumeSource: .betterDisplay, brightnessSource: .lunar))
        XCTAssertTrue(BoringViewCoordinator.shouldPresentSneakPeek(
            type: .brightness, provider: .builtin, mode: .keepBoth,
            volumeSource: .betterDisplay, brightnessSource: .lunar))
        XCTAssertTrue(BoringViewCoordinator.shouldPresentSneakPeek(
            type: .backlight, provider: nil, mode: .keepBoth,
            volumeSource: .builtin, brightnessSource: .builtin))
        XCTAssertFalse(BoringViewCoordinator.shouldPresentSneakPeek(
            type: .brightness, provider: .lunar, mode: .keepBoth,
            volumeSource: .builtin, brightnessSource: .lunar))
        for type: SneakContentType in [.mic, .battery, .download] {
            XCTAssertFalse(BoringViewCoordinator.shouldPresentSneakPeek(
                type: type, provider: nil, mode: .keepBoth,
                volumeSource: .builtin, brightnessSource: .builtin))
        }
        XCTAssertEqual(OSDPresentationMode(osdReplacement: true, osdKeepBoth: true), .replaceSystem)
    }

    func testPassiveLevelChangeIgnoresDriftUntilTheOSDIsShowing() {
        XCTAssertFalse(PassiveLevelChange.isVisible(from: 0.5, to: 0.51, sinceLastChange: 60))
        XCTAssertTrue(PassiveLevelChange.isVisible(from: 0.5, to: 0.5625, sinceLastChange: 60))
        XCTAssertTrue(PassiveLevelChange.isVisible(from: 0.5625, to: 0.57, sinceLastChange: 0.4))
        XCTAssertFalse(PassiveLevelChange.isVisible(from: 0.5, to: 0.5, sinceLastChange: 0.4))
    }
}

final class MediaAppBundleIDTests: XCTestCase {
    func testBundleIDsAreDistinctAndWellFormed() {
        let ids = [
            MediaAppBundleID.appleMusic,
            MediaAppBundleID.spotify,
            MediaAppBundleID.youTubeMusic,
        ]
        XCTAssertEqual(ids.count, Set(ids).count, "bundle IDs must be unique")
        for id in ids {
            XCTAssertFalse(id.isEmpty)
            XCTAssertTrue(id.contains("."), "malformed bundle id: \(id)")
        }
    }
}

final class PlaybackStateTests: XCTestCase {
    func testEquatableIgnoresVolatileFields() {
        var a = PlaybackState(bundleIdentifier: MediaAppBundleID.spotify, isPlaying: true)
        a.title = "Track"
        a.currentTime = 42

        var b = a
        // Volatile/monitor-side fields that must not defeat `==`:
        // playbackRate and lastUpdated are intentionally excluded.
        b.playbackRate = 0.75
        b.lastUpdated = Date()

        XCTAssertEqual(a, b)
    }

    func testEquatableTracksVolume() {
        // Volume is user-visible state, not monitor noise. Controllers that gate
        // their publish on `!=` swallow volume changes entirely if it is excluded.
        var a = PlaybackState(bundleIdentifier: MediaAppBundleID.spotify, isPlaying: true)
        a.volume = 0.4

        var b = a
        b.volume = 0.9

        XCTAssertNotEqual(a, b)
    }

    func testEquatableTracksUserVisibleFields() {
        var a = PlaybackState(bundleIdentifier: MediaAppBundleID.spotify, isPlaying: true)
        a.title = "Track"

        var b = a
        b.isFavorite = true
        XCTAssertNotEqual(a, b, "isFavorite is user-visible and must be compared")

        b = a
        b.currentTime += 1
        XCTAssertNotEqual(a, b, "position changes must be visible to == to drive UI updates")
    }
}

@MainActor final class ExpandedViewPixelTests: XCTestCase {

    /// Renders NotificationExpandedView offscreen and counts non-black
    /// pixels. Guards the reported "open notch is empty with a notification"
    /// regression.
    func testNotificationExpandedViewPaintsContent() throws {
        let notification = SystemNotification(
            id: "test-token", appName: "WhatsApp", bundleID: "net.whatsapp.WhatsApp",
            title: "Sender", subtitle: nil, body: "hello",
            receivedAt: Date())

        let view = NotificationExpandedView(notification: notification)
            .environmentObject(BoringViewModel(camera: CameraModel()))
            .frame(width: 380, height: 132)

        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = CGRect(x: 0, y: 0, width: 380, height: 132)
        hostingView.layoutSubtreeIfNeeded()

        guard let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
            XCTFail("could not create bitmap rep")
            return
        }
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)

        guard let data = rep.bitmapData else {
            XCTFail("no bitmap data")
            return
        }
        var nonBlack = 0
        let bytes = rep.pixelsWide * rep.pixelsHigh * max(1, rep.samplesPerPixel)
        for i in stride(from: 0, to: bytes, by: 4 * 40) { // sample every ~10th px
            if data[i] > 30 || data[i + 1] > 30 || data[i + 2] > 30 {
                nonBlack += 1
            }
        }
        XCTAssertGreaterThan(nonBlack, 20, "expanded view rendered ~empty")
    }
}
