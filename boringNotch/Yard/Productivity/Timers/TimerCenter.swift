//
//  TimerCenter.swift
//  Notchyard
//
//  Owns the countdown timers: starts, pauses, repeats and stops them, wakes up only when
//  something changes (plus once a second while one is running, for the display), and plays
//  the chosen sound when one ends.
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
final class TimerCenter: ObservableObject {
    static let shared = TimerCenter()

    @Published private(set) var timers: [CountdownTimer] = []
    /// The clock the views read; advanced once a second while a timer runs.
    @Published private(set) var now = Date()

    private var ticker: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        // Turning the feature off stops every timer.
        Defaults.publisher(.timersEnabled, options: [])
            .sink { [weak self] change in
                guard !change.newValue else { return }
                Task { @MainActor in self?.stopAll() }
            }
            .store(in: &cancellables)
    }

    /// Timers in closed-notch order.
    var ordered: [CountdownTimer] { CountdownSchedule.activityOrder(timers, now: now) }

    /// The most recently finished timer: its card shows in the open notch.
    var endCard: CountdownTimer? { ordered.first(where: \.isFinished) }

    var canAddTimer: Bool { timers.count < CountdownSchedule.maximumCount }

    func timer(_ id: UUID) -> CountdownTimer? { timers.first { $0.id == id } }

    // MARK: - Controls

    @discardableResult
    func start(duration: TimeInterval, label: String? = nil) -> UUID? {
        guard duration >= 1, duration <= CountdownSchedule.maximumDuration, canAddTimer else { return nil }
        let date = Date()
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let timer = CountdownTimer(
            label: trimmed.isEmpty ? CountdownSchedule.defaultLabel(for: duration) : trimmed,
            duration: duration,
            startedAt: date
        )
        timers.append(timer)
        Defaults[.timersRecentDurations] = CountdownSchedule.recentDurations(adding: Int(duration), to: Defaults[.timersRecentDurations])
        now = date
        reschedule()
        return timer.id
    }

    func togglePause(_ id: UUID) {
        let date = Date()
        update(id) { timer in
            timer.isRunning ? CountdownSchedule.pausing(timer, now: date) : CountdownSchedule.resuming(timer, now: date)
        }
    }

    func repeatTimer(_ id: UUID) {
        let date = Date()
        update(id) { CountdownSchedule.repeating($0, now: date) }
    }

    func stop(_ id: UUID) {
        timers.removeAll { $0.id == id }
        reschedule()
    }

    func stopAll() {
        timers.removeAll()
        reschedule()
    }

    private func update(_ id: UUID, _ change: (CountdownTimer) -> CountdownTimer) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        timers[index] = change(timers[index])
        now = Date()
        reschedule()
    }

    // MARK: - Timing

    private func reschedule() {
        ticker?.cancel()
        guard !timers.isEmpty else { return }
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.advance(to: Date())
                guard let wait = self.nextWake() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Seconds until the next display second of a running timer, or the next event.
    private func nextWake() -> TimeInterval? {
        let date = Date()
        var candidates: [TimeInterval] = []
        if let event = CountdownSchedule.nextEvent(in: timers) {
            candidates.append(event.timeIntervalSince(date))
        }
        for timer in timers where timer.isRunning {
            // Wake just after the shown (rounded-up) second changes.
            let remaining = timer.remaining(at: date)
            let fraction = remaining - floor(remaining)
            candidates.append(fraction > 0.01 ? fraction + 0.01 : 1)
        }
        guard let soonest = candidates.min() else { return nil }
        return max(0.05, soonest)
    }

    private func advance(to date: Date) {
        let step = CountdownSchedule.finishing(timers, now: date)
        let remaining = CountdownSchedule.expiring(step.timers, now: date)
        if remaining != timers { timers = remaining }
        now = date
        if !step.finished.isEmpty { announceEnd() }
    }

    private func announceEnd() {
        TimerSound.playChosen()
        if Defaults[.enableHaptics] {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }
}

extension Defaults.Keys {
    /// The Timers workspace and its closed-notch countdowns. Off by default.
    static let timersEnabled = Key<Bool>("timersEnabled", default: false)
    /// Show running timers in the closed notch's live activity stack.
    static let timersShowInClosedNotch = Key<Bool>("timersShowInClosedNotch", default: true)
    /// The sound played when a timer ends: "" for none, "system:<name>" or "file".
    static let timersSound = Key<String>("timersSound", default: "system:Glass")
    /// Security-scoped bookmark of the user's own sound file.
    static let timersSoundFileBookmark = Key<Data?>("timersSoundFileBookmark", default: nil)
    /// The last durations used in the pickers, in seconds, newest first.
    static let timersRecentDurations = Key<[Int]>("timersRecentDurations", default: [300, 900, 1500])
}
