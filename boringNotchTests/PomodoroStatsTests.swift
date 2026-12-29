//
//  PomodoroStatsTests.swift
//  boringNotchTests
//
//  Focus statistics are keyed by local day: sessions on the same day add up,
//  the 7-day total spans day boundaries, and old days are pruned.
//

import XCTest

@testable import boringNotch

@MainActor
final class PomodoroStatsTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .gmt
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    func testSessionsOnTheSameLocalDayAccumulate() {
        var stats: [String: PomodoroDayStat] = [:]
        stats = PomodoroManager.recording(focusSeconds: 1500, on: date(2026, 3, 1, hour: 0), in: stats, calendar: calendar)
        stats = PomodoroManager.recording(focusSeconds: 900, on: date(2026, 3, 1, hour: 23), in: stats, calendar: calendar)

        XCTAssertEqual(stats, ["2026-03-01": PomodoroDayStat(sessions: 2, focusSeconds: 2400)])
    }

    func testWeekTotalIncludesTodayAndSixPreviousDaysOnly() {
        var stats: [String: PomodoroDayStat] = [:]
        for day in 1...10 {
            stats = PomodoroManager.recording(focusSeconds: 60, on: date(2026, 1, day), in: stats, calendar: calendar)
        }

        let week = PomodoroManager.total(days: 7, endingAt: date(2026, 1, 10), in: stats, calendar: calendar)
        XCTAssertEqual(week, PomodoroDayStat(sessions: 7, focusSeconds: 420))

        let today = PomodoroManager.total(days: 1, endingAt: date(2026, 1, 10), in: stats, calendar: calendar)
        XCTAssertEqual(today, PomodoroDayStat(sessions: 1, focusSeconds: 60))
    }

    func testRecordingPrunesDaysOutsideTheRetentionWindow() {
        let old = ["2025-12-01": PomodoroDayStat(sessions: 3, focusSeconds: 4500)]
        let now = date(2026, 1, 15)

        let stats = PomodoroManager.recording(focusSeconds: 1500, on: now, in: old, calendar: calendar)

        XCTAssertEqual(stats, ["2026-01-15": PomodoroDayStat(sessions: 1, focusSeconds: 1500)])
    }
}
