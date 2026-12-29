//
//  CountdownScheduleTests.swift
//  boringNotchTests
//

import XCTest
@testable import boringNotch

final class CountdownScheduleTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testTimersFinishAtTheirEndDateAndOthersKeepRunning() {
        let short = CountdownTimer(label: "tea", duration: 60, startedAt: start)
        let long = CountdownTimer(label: "pasta", duration: 600, startedAt: start)
        let step = CountdownSchedule.finishing([short, long], now: start.addingTimeInterval(61))
        XCTAssertEqual(step.finished, [short.id])
        XCTAssertEqual(step.timers[0].state, .finished(at: start.addingTimeInterval(60)))
        XCTAssertTrue(step.timers[1].isRunning)
        XCTAssertEqual(step.timers[1].remaining(at: start.addingTimeInterval(61)), 539, accuracy: 0.001)
        // Finishing again reports nothing new.
        XCTAssertTrue(CountdownSchedule.finishing(step.timers, now: start.addingTimeInterval(62)).finished.isEmpty)
    }

    func testEndCardLeavesAfterAMinute() {
        var timer = CountdownTimer(label: "x", duration: 10, startedAt: start)
        timer.state = .finished(at: start.addingTimeInterval(10))
        XCTAssertEqual(CountdownSchedule.expiring([timer], now: start.addingTimeInterval(69)).count, 1)
        XCTAssertTrue(CountdownSchedule.expiring([timer], now: start.addingTimeInterval(70)).isEmpty)
        XCTAssertEqual(CountdownSchedule.nextEvent(in: [timer]), start.addingTimeInterval(70))
    }

    func testNextEventIsTheSoonestEndAndIgnoresPausedTimers() {
        let a = CountdownTimer(label: "a", duration: 300, startedAt: start)
        let b = CountdownTimer(label: "b", duration: 120, startedAt: start)
        let paused = CountdownSchedule.pausing(CountdownTimer(label: "c", duration: 30, startedAt: start), now: start.addingTimeInterval(5))
        XCTAssertEqual(CountdownSchedule.nextEvent(in: [a, b, paused]), start.addingTimeInterval(120))
        XCTAssertNil(CountdownSchedule.nextEvent(in: [paused]))
    }

    func testPauseKeepsRemainingTimeAndResumeContinuesFromIt() {
        let timer = CountdownTimer(label: "x", duration: 100, startedAt: start)
        let paused = CountdownSchedule.pausing(timer, now: start.addingTimeInterval(40))
        XCTAssertEqual(paused.state, .paused(remaining: 60))
        XCTAssertEqual(paused.remaining(at: start.addingTimeInterval(500)), 60)
        let resumed = CountdownSchedule.resuming(paused, now: start.addingTimeInterval(500))
        XCTAssertEqual(resumed.state, .running(endDate: start.addingTimeInterval(560)))
    }

    func testRepeatRestartsWithTheFullDuration() {
        var timer = CountdownTimer(label: "x", duration: 90, startedAt: start)
        timer.state = .finished(at: start.addingTimeInterval(90))
        let repeated = CountdownSchedule.repeating(timer, now: start.addingTimeInterval(100))
        XCTAssertEqual(repeated.state, .running(endDate: start.addingTimeInterval(190)))
        XCTAssertEqual(repeated.id, timer.id)
    }

    func testActivityOrderPutsFinishedFirstThenSoonestThenPaused() {
        let later = CountdownTimer(label: "later", duration: 600, startedAt: start)
        let sooner = CountdownTimer(label: "sooner", duration: 60, startedAt: start)
        let paused = CountdownSchedule.pausing(CountdownTimer(label: "paused", duration: 30, startedAt: start), now: start)
        var done = CountdownTimer(label: "done", duration: 5, startedAt: start)
        done.state = .finished(at: start.addingTimeInterval(5))
        let order = CountdownSchedule.activityOrder([later, paused, sooner, done], now: start.addingTimeInterval(6))
        XCTAssertEqual(order.map(\.label), ["done", "sooner", "later", "paused"])
    }

    func testFormattingRoundsUpAndShowsHoursOnlyWhenNeeded() {
        XCTAssertEqual(CountdownSchedule.formatted(0.2), "0:01")
        XCTAssertEqual(CountdownSchedule.formatted(65), "1:05")
        XCTAssertEqual(CountdownSchedule.formatted(3723), "1:02:03")
        XCTAssertEqual(CountdownSchedule.duration(hours: 1, minutes: 2, seconds: 3), 3723)
    }

    func testRecentDurationsMoveToTheFrontWithoutRepeats() {
        XCTAssertEqual(CountdownSchedule.recentDurations(adding: 900, to: [300, 900, 1500]), [900, 300, 1500])
        XCTAssertEqual(CountdownSchedule.recentDurations(adding: 60, to: [1, 2, 3, 4]), [60, 1, 2, 3])
    }

    func testWheelAccumulatesSlowScrollsAndWraps() {
        var wheel = WheelStepAccumulator(threshold: 10)
        XCTAssertEqual(wheel.add(4), 0)
        XCTAssertEqual(wheel.add(7), 1)
        XCTAssertEqual(wheel.add(25), 2)
        // Reversing direction drops the leftover.
        XCTAssertEqual(wheel.add(-9), 0)
        XCTAssertEqual(wheel.add(-2), -1)
        XCTAssertEqual(WheelStepAccumulator.step(59, by: 1, in: 0...59), 0)
        XCTAssertEqual(WheelStepAccumulator.step(0, by: -1, in: 0...59), 59)
        XCTAssertEqual(WheelStepAccumulator.step(3, by: -25, in: 0...23), 2)
    }
}
