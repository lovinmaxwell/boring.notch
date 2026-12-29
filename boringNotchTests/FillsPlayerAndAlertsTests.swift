//
//  FillsPlayerAndAlertsTests.swift
//  Notchyard
//

import Defaults
import XCTest
@testable import boringNotch

final class FollowedSourceTests: XCTestCase {
    func testFollowedSourceWinsWhilePlaying() {
        XCTAssertEqual(PriorityMediaController.selectLiveIndex(active: [true, true], playing: [true, true], followed: 1), 1)
        XCTAssertEqual(PriorityMediaController.selectLiveIndex(active: [true, true], playing: [true, true], followed: nil), 0)
    }

    func testPriorityReturnsWhenTheFollowedSourceStops() {
        XCTAssertEqual(PriorityMediaController.selectLiveIndex(active: [true, true], playing: [true, false], followed: 1), 0)
        XCTAssertEqual(PriorityMediaController.selectLiveIndex(active: [true, false], playing: [true, true], followed: 1), 0)
        XCTAssertEqual(PriorityMediaController.selectLiveIndex(active: [true], playing: [true], followed: 4), 0)
    }

    func testNextPlayingSourceWrapsRound() {
        let playing: [MediaControllerType] = [.spotify, .appleMusic, .nowPlaying]
        XCTAssertEqual(MusicManager.nextPlayingSource(after: .spotify, in: playing), .appleMusic)
        XCTAssertEqual(MusicManager.nextPlayingSource(after: .nowPlaying, in: playing), .spotify)
        XCTAssertEqual(MusicManager.nextPlayingSource(after: .youtubeMusic, in: playing), .spotify)
        XCTAssertNil(MusicManager.nextPlayingSource(after: .spotify, in: [.spotify]))
    }
}

final class QuickControlsAndHUDTests: XCTestCase {
    func testHoverOpenWaitsOnControlsAndDuringThePeek() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        XCTAssertTrue(ClosedNotchQuickControls.holdsHoverOpen(isOverControl: true, holdUntil: .distantPast, now: now))
        XCTAssertTrue(ClosedNotchQuickControls.holdsHoverOpen(isOverControl: false, holdUntil: now.addingTimeInterval(1), now: now))
        XCTAssertFalse(ClosedNotchQuickControls.holdsHoverOpen(isOverControl: false, holdUntil: now, now: now))
    }

    func testHoldDurationIsBounded() {
        XCTAssertEqual(ClosedNotchQuickControls.holdDuration(peekDuration: 0.2), 1.5)
        XCTAssertEqual(ClosedNotchQuickControls.holdDuration(peekDuration: 4), 4)
        XCTAssertEqual(ClosedNotchQuickControls.holdDuration(peekDuration: 60), 10)
        XCTAssertEqual(ClosedNotchQuickControls.holdDuration(peekDuration: .infinity), 1.5)
    }

    func testIconOnlyStyleAlwaysShowsTheValue() {
        XCTAssertTrue(InlineOSDStyle.showsValue(iconOnly: true, showPercentage: false))
        XCTAssertFalse(InlineOSDStyle.showsValue(iconOnly: false, showPercentage: false))
        XCTAssertTrue(InlineOSDStyle.showsValue(iconOnly: false, showPercentage: true))
    }
}

final class PlayerVisualizerGeometryTests: XCTestCase {
    func testPausedIsFlatAndCapturedLevelsAreClamped() {
        XCTAssertEqual(PlayerVisualizerGeometry.levels(captured: [0.5, 0.5], isPlaying: false, time: 3, count: 2), [0, 0])
        XCTAssertEqual(PlayerVisualizerGeometry.levels(captured: [-1, 0.25, 2], isPlaying: true, time: 3, count: 3), [0, 0.25, 1])
    }

    func testMadeUpMotionStaysInRangeAndMoves() {
        let a = PlayerVisualizerGeometry.levels(captured: nil, isPlaying: true, time: 1, count: 6)
        let b = PlayerVisualizerGeometry.levels(captured: nil, isPlaying: true, time: 1.4, count: 6)
        XCTAssertEqual(a.count, 6)
        XCTAssertTrue(a.allSatisfy { (0...1).contains($0) })
        XCTAssertNotEqual(a, b)
        // A capture of the wrong size falls back to the made-up motion.
        XCTAssertEqual(PlayerVisualizerGeometry.levels(captured: [1], isPlaying: true, time: 1, count: 6), a)
    }

    func testRingStaysInsideItsFrame() {
        let rect = CGRect(x: 0, y: 0, width: 18, height: 14)
        for levels in [[CGFloat](repeating: 0, count: 6), [CGFloat](repeating: 1, count: 6), [0, 1, 0.5, 0.2, 1, 0]] {
            let points = PlayerVisualizerGeometry.ringPoints(levels: levels, in: rect)
            XCTAssertEqual(points.count, 48)
            for point in points {
                XCTAssertLessThanOrEqual(hypot(point.x - rect.midX, point.y - rect.midY), 7.0001)
            }
        }
        let quiet = PlayerVisualizerGeometry.ringPoints(levels: [0, 0, 0], in: rect)
        XCTAssertTrue(quiet.allSatisfy { abs(hypot($0.x - rect.midX, $0.y - rect.midY) - 3.5) < 0.001 })
    }

    func testWaveClosesAtBothEndsAndStaysInside() {
        let rect = CGRect(x: 0, y: 0, width: 18, height: 14)
        let points = PlayerVisualizerGeometry.wavePoints(levels: [1, 1, 1, 1, 1, 1], in: rect)
        XCTAssertEqual(points.first?.x, 0)
        XCTAssertEqual(points.last?.x, 18)
        XCTAssertTrue(points.allSatisfy { $0.y >= rect.minY && $0.y <= rect.midY })
        // Ends taper to the minimum height.
        XCTAssertEqual(points.first!.y, rect.midY - 7 * 0.06, accuracy: 0.001)
        XCTAssertLessThan(points[12].y, points[1].y)
    }
}

final class BatteryAlertTests: XCTestCase {
    func testFullAlertOncePerChargeCycle() {
        var tracker = BatteryAlertTracker(level: 90, isPluggedIn: true, lowThreshold: 20)
        XCTAssertNil(tracker.update(level: 99, isPluggedIn: true, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        XCTAssertEqual(tracker.update(level: 100, isPluggedIn: true, lowThreshold: 20, fullEnabled: true, lowEnabled: true), .fullyCharged)
        XCTAssertNil(tracker.update(level: 100, isPluggedIn: true, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        // Unplug and replug near full: no repeat until the charge fell below 95%.
        XCTAssertNil(tracker.update(level: 99, isPluggedIn: false, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        XCTAssertNil(tracker.update(level: 100, isPluggedIn: true, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        XCTAssertNil(tracker.update(level: 90, isPluggedIn: false, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        XCTAssertEqual(tracker.update(level: 100, isPluggedIn: true, lowThreshold: 20, fullEnabled: true, lowEnabled: true), .fullyCharged)
    }

    func testLowAlertOncePerCrossing() {
        var tracker = BatteryAlertTracker(level: 40, isPluggedIn: false, lowThreshold: 20)
        XCTAssertNil(tracker.update(level: 21, isPluggedIn: false, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        XCTAssertEqual(tracker.update(level: 20, isPluggedIn: false, lowThreshold: 20, fullEnabled: true, lowEnabled: true), .low)
        XCTAssertNil(tracker.update(level: 15, isPluggedIn: false, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        // Plugging in briefly without charging past the threshold does not repeat it.
        XCTAssertNil(tracker.update(level: 15, isPluggedIn: true, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        XCTAssertNil(tracker.update(level: 15, isPluggedIn: false, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        XCTAssertNil(tracker.update(level: 30, isPluggedIn: true, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        XCTAssertEqual(tracker.update(level: 19, isPluggedIn: false, lowThreshold: 20, fullEnabled: true, lowEnabled: true), .low)
    }

    func testLaunchingInAnAlertConditionShowsNothing() {
        var full = BatteryAlertTracker(level: 100, isPluggedIn: true, lowThreshold: 20)
        XCTAssertNil(full.update(level: 100, isPluggedIn: true, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
        var low = BatteryAlertTracker(level: 10, isPluggedIn: false, lowThreshold: 20)
        XCTAssertNil(low.update(level: 9, isPluggedIn: false, lowThreshold: 20, fullEnabled: true, lowEnabled: true))
    }

    func testSwitchedOffAlertsStillDisarm() {
        var tracker = BatteryAlertTracker(level: 50, isPluggedIn: false, lowThreshold: 20)
        XCTAssertNil(tracker.update(level: 20, isPluggedIn: false, lowThreshold: 20, fullEnabled: false, lowEnabled: false))
        XCTAssertFalse(tracker.lowArmed)
    }

    func testThresholdIsClamped() {
        XCTAssertEqual(BatteryAlertTracker.clamped(1), 5)
        XCTAssertEqual(BatteryAlertTracker.clamped(80), 50)
    }

    func testTintKeepsTheOldColoursWhenNotGraded() {
        func tint(_ level: Float, plugged: Bool = false, graded: Bool) -> BatteryTint {
            BatteryTint.of(level: level, isCharging: false, isPluggedIn: plugged, isInLowPowerMode: false, graded: graded, lowThreshold: 20)
        }
        XCTAssertEqual(tint(20, graded: false), .red)
        XCTAssertEqual(tint(25, graded: false), .white)
        XCTAssertEqual(tint(10, plugged: true, graded: false), .green)
        XCTAssertEqual(tint(100, graded: false), .green)
        XCTAssertEqual(tint(30, graded: true), .yellow)
        XCTAssertEqual(tint(31, graded: true), .white)
        XCTAssertEqual(tint(20, graded: true), .red)
        XCTAssertEqual(BatteryTint.of(level: 80, isCharging: false, isPluggedIn: false, isInLowPowerMode: true, graded: true, lowThreshold: 20), .yellow)
    }
}

final class NewCalendarEventTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testTimedEventLastsItsLength() {
        let draft = NewCalendarEventDraft(title: "Lunch", start: date(2026, 3, 4, 12, 0), length: .halfHour, calendarID: "c")
        let interval = draft.interval(in: calendar)
        XCTAssertEqual(interval.end, date(2026, 3, 4, 12, 30))
        XCTAssertFalse(interval.isAllDay)
    }

    func testAllDayCoversTheWholeDayAcrossDaylightSaving() {
        // 29 March 2026 is 23 hours long in Berlin.
        let draft = NewCalendarEventDraft(title: "Trip", start: date(2026, 3, 29, 15, 0), length: .allDay, calendarID: "c")
        let interval = draft.interval(in: calendar)
        XCTAssertEqual(interval.start, date(2026, 3, 29, 0, 0))
        XCTAssertEqual(interval.end, date(2026, 3, 30, 0, 0))
        XCTAssertTrue(interval.isAllDay)
    }

    func testCanSaveNeedsATitleAndACalendar() {
        var draft = NewCalendarEventDraft(title: "   ", start: Date(), calendarID: "c")
        XCTAssertFalse(draft.canSave)
        draft.title = " Call "
        XCTAssertTrue(draft.canSave)
        XCTAssertEqual(draft.trimmedTitle, "Call")
        draft.calendarID = nil
        XCTAssertFalse(draft.canSave)
    }

    func testSuggestedStart() {
        let now = date(2026, 5, 6, 10, 7)
        XCTAssertEqual(NewCalendarEventDraft.suggestedStart(on: now, now: now, calendar: calendar), date(2026, 5, 6, 10, 15))
        XCTAssertEqual(NewCalendarEventDraft.suggestedStart(on: date(2026, 5, 6, 0, 0), now: date(2026, 5, 6, 23, 50), calendar: calendar), date(2026, 5, 7, 0, 0))
        XCTAssertEqual(NewCalendarEventDraft.suggestedStart(on: date(2026, 5, 9, 0, 0), now: now, calendar: calendar), date(2026, 5, 9, 9, 0))
    }

    func testPreferredCalendar() {
        XCTAssertEqual(NewCalendarEventDraft.preferredCalendarID(writable: ["a", "b"], lastUsed: "b", systemDefault: "a"), "b")
        XCTAssertEqual(NewCalendarEventDraft.preferredCalendarID(writable: ["a", "b"], lastUsed: "gone", systemDefault: "b"), "b")
        XCTAssertEqual(NewCalendarEventDraft.preferredCalendarID(writable: ["a", "b"], lastUsed: nil, systemDefault: "readonly"), "a")
        XCTAssertNil(NewCalendarEventDraft.preferredCalendarID(writable: [], lastUsed: "a", systemDefault: "a"))
    }
}
