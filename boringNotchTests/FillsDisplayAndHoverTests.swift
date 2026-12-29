//
//  FillsDisplayAndHoverTests.swift
//  Notchyard
//

import XCTest
@testable import boringNotch

final class NotchHoverTimingTests: XCTestCase {
    func testCloseDelayIsClampedToTheSettingRange() {
        XCTAssert(NotchHoverTiming.closeDelayMilliseconds(0.35) == 350)
        XCTAssert(NotchHoverTiming.closeDelayMilliseconds(-1) == 0)
        XCTAssert(NotchHoverTiming.closeDelayMilliseconds(10) == 3000)
        XCTAssert(NotchHoverTiming.closeDelayMilliseconds(.nan) == 350)
        XCTAssert(NotchHoverTiming.closeDelayMilliseconds(1.2345) == 1235)
    }
}

final class NotchDisplaySelectionTests: XCTestCase {
    let connected = ["A", "B", "C"]

    func testAllDisplaysGetANotch() {
        XCTAssert(NotchDisplaySelection.notchDisplayUUIDs(mode: .allDisplays, connected: connected, chosen: [], main: "A") == connected)
    }

    func testChosenDisplaysKeepConnectionOrder() {
        let result = NotchDisplaySelection.notchDisplayUUIDs(
            mode: .chosenDisplays, connected: connected, chosen: ["C", "A", "Z"], main: "B")
        XCTAssert(result == ["A", "C"])
    }

    func testUnpluggedChoiceFallsBackToMainDisplay() {
        XCTAssert(NotchDisplaySelection.notchDisplayUUIDs(mode: .chosenDisplays, connected: connected, chosen: ["Z"], main: "B") == ["B"])
        XCTAssert(NotchDisplaySelection.notchDisplayUUIDs(mode: .chosenDisplays, connected: connected, chosen: [], main: nil) == ["A"])
        XCTAssert(NotchDisplaySelection.notchDisplayUUIDs(mode: .chosenDisplays, connected: [], chosen: ["A"], main: nil).isEmpty)
    }

    func testSingleNotchModesHaveNoPerDisplayList() {
        for mode in [DisplayMode.preferredDisplay, .fallbackIfPreferredUnavailable, .activeDisplay] {
            XCTAssert(!mode.isPerDisplay)
            XCTAssert(NotchDisplaySelection.notchDisplayUUIDs(mode: mode, connected: connected, chosen: ["A"], main: "A").isEmpty)
        }
        XCTAssert(DisplayMode.allDisplays.isPerDisplay)
        XCTAssert(DisplayMode.chosenDisplays.isPerDisplay)
    }

    func testTogglingNeverEmptiesTheChoice() {
        XCTAssert(NotchDisplaySelection.toggling("A", in: ["A"], connected: connected) == ["A"])
        XCTAssert(NotchDisplaySelection.toggling("B", in: ["A"], connected: connected) == ["A", "B"])
        XCTAssert(NotchDisplaySelection.toggling("A", in: ["A", "B"], connected: connected) == ["B"])
    }

    func testTogglingKeepsDisconnectedChoices() {
        XCTAssert(NotchDisplaySelection.toggling("B", in: ["A", "Z"], connected: connected) == ["A", "B", "Z"])
        // Only the disconnected display is chosen: the connected one is added, never removed below one.
        XCTAssert(NotchDisplaySelection.toggling("A", in: ["Z", "A"], connected: connected) == ["Z", "A"])
    }
}

final class FullscreenPolicyTests: XCTestCase {
    func testHideOptions() {
        XCTAssert(FullscreenPolicy.hidesNotch(option: .always, runsMediaApp: false, displayHasNotch: true))
        XCTAssert(!FullscreenPolicy.hidesNotch(option: .never, runsMediaApp: true, displayHasNotch: false))
        XCTAssert(FullscreenPolicy.hidesNotch(option: .nowPlayingOnly, runsMediaApp: true, displayHasNotch: true))
        XCTAssert(!FullscreenPolicy.hidesNotch(option: .nowPlayingOnly, runsMediaApp: false, displayHasNotch: false))
        // Nothing playing: the media-only option hides for every app, as it always did.
        XCTAssert(FullscreenPolicy.hidesNotch(option: .nowPlayingOnly, runsMediaApp: nil, displayHasNotch: true))
    }

    func testNotchedDisplaysKeepTheNotchOverFullScreenApps() {
        XCTAssert(!FullscreenPolicy.hidesNotch(option: .withoutNotchOnly, runsMediaApp: true, displayHasNotch: true))
        XCTAssert(FullscreenPolicy.hidesNotch(option: .withoutNotchOnly, runsMediaApp: nil, displayHasNotch: false))
    }

    func testActivitiesFilteredOnlyWhileHiding() {
        let items: [LiveActivityItem] = [.music, .pomodoro, .microphone, .keepAwake]
        XCTAssert(FullscreenPolicy.visibleActivities(items, fullscreenHiding: false, shown: []) == items)
        XCTAssert(FullscreenPolicy.visibleActivities(items, fullscreenHiding: true, shown: []).isEmpty)
        XCTAssert(FullscreenPolicy.visibleActivities(items, fullscreenHiding: true, shown: [.timer, .keepAwake]) == [.pomodoro, .keepAwake])
    }

    func testDefaultsKeepWhatAlreadyShowedOverFullScreen() {
        XCTAssert(FullscreenActivityKind.shownByDefault == [.powerAndBluetooth, .systemIndicators])
        XCTAssert(FullscreenPolicy.allows(.systemIndicators, fullscreenHiding: true, shown: FullscreenActivityKind.shownByDefault))
        XCTAssert(!FullscreenPolicy.allows(.music, fullscreenHiding: true, shown: FullscreenActivityKind.shownByDefault))
        XCTAssert(FullscreenPolicy.allows(.music, fullscreenHiding: false, shown: []))
    }

    func testEveryActivityMapsToAKind() {
        XCTAssert(FullscreenActivityKind(.music) == .music)
        XCTAssert(FullscreenActivityKind(.pomodoro) == .timer)
        XCTAssert(FullscreenActivityKind(.agents) == .agents)
        XCTAssert(FullscreenActivityKind(.keepAwake) == .keepAwake)
        XCTAssert(FullscreenActivityKind(.microphone) == .microphone)
    }
}
