//
//  CountdownTimer.swift
//  Notchyard
//
//  Countdown timers that run side by side, and the pure scheduling rules behind them:
//  when each ends, the order they take in the closed notch, and when an end card leaves.
//

import Foundation

struct CountdownTimer: Identifiable, Equatable {
    enum State: Equatable {
        case running(endDate: Date)
        case paused(remaining: TimeInterval)
        case finished(at: Date)
    }

    let id: UUID
    var label: String
    /// The length the timer was started with; Repeat starts it again with this.
    var duration: TimeInterval
    var state: State

    init(id: UUID = UUID(), label: String, duration: TimeInterval, startedAt: Date) {
        self.id = id
        self.label = label
        self.duration = duration
        state = .running(endDate: startedAt.addingTimeInterval(duration))
    }

    var isRunning: Bool { if case .running = state { true } else { false } }
    var isFinished: Bool { if case .finished = state { true } else { false } }

    func remaining(at now: Date) -> TimeInterval {
        switch state {
        case .running(let endDate): max(0, endDate.timeIntervalSince(now))
        case .paused(let remaining): remaining
        case .finished: 0
        }
    }

    /// 0 at the start, 1 at the end.
    func progress(at now: Date) -> Double {
        guard duration > 0 else { return 1 }
        return min(1, max(0, 1 - remaining(at: now) / duration))
    }
}

enum CountdownSchedule {
    /// How long a finished timer's card stays before it leaves on its own.
    static let endCardLifetime: TimeInterval = 60
    /// Most timers that can exist at once.
    static let maximumCount = 8
    /// Longest timer the pickers can set (23:59:59).
    static let maximumDuration: TimeInterval = 23 * 3600 + 59 * 60 + 59

    static func duration(hours: Int, minutes: Int, seconds: Int) -> TimeInterval {
        TimeInterval(max(0, hours) * 3600 + max(0, minutes) * 60 + max(0, seconds))
    }

    /// Marks running timers whose end date has passed as finished (at their end date)
    /// and returns the ids that finished in this step.
    static func finishing(_ timers: [CountdownTimer], now: Date) -> (timers: [CountdownTimer], finished: [UUID]) {
        var finished: [UUID] = []
        let updated = timers.map { timer -> CountdownTimer in
            guard case .running(let endDate) = timer.state, endDate <= now else { return timer }
            var timer = timer
            timer.state = .finished(at: endDate)
            finished.append(timer.id)
            return timer
        }
        return (updated, finished)
    }

    /// Drops finished timers whose card has been up for `endCardLifetime`.
    static func expiring(_ timers: [CountdownTimer], now: Date) -> [CountdownTimer] {
        timers.filter { timer in
            guard case .finished(let at) = timer.state else { return true }
            return now.timeIntervalSince(at) < endCardLifetime
        }
    }

    /// The next moment something changes: a running timer ends or an end card leaves.
    static func nextEvent(in timers: [CountdownTimer]) -> Date? {
        timers.compactMap { timer -> Date? in
            switch timer.state {
            case .running(let endDate): endDate
            case .finished(let at): at.addingTimeInterval(endCardLifetime)
            case .paused: nil
            }
        }.min()
    }

    /// Order in the closed-notch stack: finished timers first (newest first), then running
    /// ones by the soonest end, then paused ones by the least time left.
    static func activityOrder(_ timers: [CountdownTimer], now: Date) -> [CountdownTimer] {
        func rank(_ timer: CountdownTimer) -> (Int, TimeInterval) {
            switch timer.state {
            case .finished(let at): (0, -at.timeIntervalSinceReferenceDate)
            case .running(let endDate): (1, endDate.timeIntervalSinceReferenceDate)
            case .paused(let remaining): (2, remaining)
            }
        }
        return timers.sorted { rank($0) < rank($1) }
    }

    static func pausing(_ timer: CountdownTimer, now: Date) -> CountdownTimer {
        guard case .running = timer.state else { return timer }
        var timer = timer
        timer.state = .paused(remaining: timer.remaining(at: now))
        return timer
    }

    static func resuming(_ timer: CountdownTimer, now: Date) -> CountdownTimer {
        guard case .paused(let remaining) = timer.state else { return timer }
        var timer = timer
        timer.state = .running(endDate: now.addingTimeInterval(remaining))
        return timer
    }

    /// Starts the timer again from its full length.
    static func repeating(_ timer: CountdownTimer, now: Date) -> CountdownTimer {
        var timer = timer
        timer.state = .running(endDate: now.addingTimeInterval(timer.duration))
        return timer
    }

    /// The quick-start list: `duration` moved to the front, no repeats, at most `limit`.
    static func recentDurations(adding duration: Int, to recent: [Int], limit: Int = 4) -> [Int] {
        Array(([duration] + recent.filter { $0 != duration }).prefix(limit))
    }

    /// "4:05" under an hour, "1:02:03" from an hour; rounds up so a timer never shows 0:00 early.
    static func formatted(_ remaining: TimeInterval) -> String {
        let total = max(0, Int(remaining.rounded(.up)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    /// A default name for a new timer ("5 min", "1 h 30 min", "45 s").
    static func defaultLabel(for duration: TimeInterval) -> String {
        let total = Int(duration)
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append(String(localized: "\(hours) h", comment: "Timer name part, hours")) }
        if minutes > 0 { parts.append(String(localized: "\(minutes) min", comment: "Timer name part, minutes")) }
        if seconds > 0 || parts.isEmpty { parts.append(String(localized: "\(seconds) s", comment: "Timer name part, seconds")) }
        return parts.joined(separator: " ")
    }
}

/// Turns scroll-wheel or drag distance into whole picker steps, keeping the remainder so
/// slow trackpad scrolls still add up.
struct WheelStepAccumulator {
    /// Points of scrolling per step.
    let threshold: CGFloat
    private(set) var pending: CGFloat = 0

    init(threshold: CGFloat) {
        self.threshold = threshold
    }

    /// Adds `delta` points and returns the whole steps it completes (positive = up = larger value).
    mutating func add(_ delta: CGFloat) -> Int {
        // A change of direction starts counting afresh.
        if pending != 0, (pending > 0) != (delta > 0) { pending = 0 }
        pending += delta
        let steps = Int(pending / threshold)
        pending -= CGFloat(steps) * threshold
        return steps
    }

    mutating func reset() { pending = 0 }

    /// Steps `value` by `steps` inside `range`, wrapping around like a clock wheel.
    static func step(_ value: Int, by steps: Int, in range: ClosedRange<Int>) -> Int {
        let count = range.count
        guard count > 0 else { return value }
        let offset = ((value - range.lowerBound + steps) % count + count) % count
        return range.lowerBound + offset
    }
}
