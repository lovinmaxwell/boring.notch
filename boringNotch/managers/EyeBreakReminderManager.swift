//
//  EyeBreakReminderManager.swift
//  boringNotch
//
//  20-20-20 eye-break reminders: after a stretch of active screen time, a
//  short countdown asks the user to look away. Time only accrues while the
//  system and displays are awake and the user session is active.
//

import AppKit
import Combine
import Defaults
import Foundation

struct EyeBreakBannerState: Equatable {
    var remainingSeconds: Int
    var breakDurationSeconds: Int
    var snoozeMinutes: Int
}

#if DEBUG
struct EyeBreakDebugState: Equatable {
    var activeSecondsAccumulated: Int = 0
    var duePending: Bool = false
    var isAccruingActiveTime: Bool = false
}
#endif

@MainActor
final class EyeBreakReminderManager: ObservableObject {
    static let shared = EyeBreakReminderManager()

    /// The break currently counting down; nil when no reminder is showing.
    @Published private(set) var banner: EyeBreakBannerState?
    #if DEBUG
    @Published private(set) var debugState: EyeBreakDebugState = .init()
    #endif

    private var activeSecondsAccumulated: TimeInterval = 0
    private var duePending: Bool = false
    private var snoozeUntil: Date?
    private var debugIgnoreActivityUntilDismiss: Bool = false
    private var lastMonitorDate: Date?
    private var didPauseMediaForReminder: Bool = false

    private var isSystemSleeping: Bool = false
    private var isDisplaySleeping: Bool = false
    private var isSessionActive: Bool = true

    private var monitorTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var mediaCommandTask: Task<Void, Never>?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    private let accrualTickSeconds: TimeInterval = 5

    private init() {
        setupSystemStateObservers()
        // Emits the current value first, which starts the monitor when the
        // feature is already on.
        Defaults.publisher(.eyeBreakEnabled)
            .receive(on: RunLoop.main)
            .sink { [weak self] change in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if change.newValue {
                        self.startMonitoring()
                    } else {
                        self.stopMonitoring()
                    }
                }
            }
            .store(in: &cancellables)
    }

    func skipBreak() {
        guard banner != nil else { return }
        resetCycle()
    }

    func snoozeBreak() {
        guard banner != nil else { return }

        dismissBanner()
        resumeMediaIfNeeded()
        duePending = true
        snoozeUntil = Date().addingTimeInterval(TimeInterval(validSnoozeMinutes() * 60))
        updateDebugState()
    }

    #if DEBUG
    func debugTriggerReminderNow() {
        snoozeUntil = nil
        duePending = true
        debugIgnoreActivityUntilDismiss = true
        presentBreakBanner(force: true)
        updateDebugState()
    }

    func debugResetState() {
        resetCycle()
    }
    #endif

    private func setupSystemStateObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        func observe(_ name: Notification.Name, _ handler: @escaping @MainActor @Sendable (EyeBreakReminderManager) -> Void) {
            let observer = workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    handler(self)
                }
            }
            workspaceObservers.append(observer)
        }

        observe(NSWorkspace.willSleepNotification) {
            $0.isSystemSleeping = true
            $0.handleNonAccruingTransition()
        }
        observe(NSWorkspace.didWakeNotification) { $0.isSystemSleeping = false }
        observe(NSWorkspace.screensDidSleepNotification) {
            $0.isDisplaySleeping = true
            $0.handleNonAccruingTransition()
        }
        observe(NSWorkspace.screensDidWakeNotification) { $0.isDisplaySleeping = false }
        observe(NSWorkspace.sessionDidResignActiveNotification) {
            $0.isSessionActive = false
            $0.handleNonAccruingTransition()
        }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { $0.isSessionActive = true }
    }

    private func startMonitoring() {
        guard monitorTask == nil else { return }
        lastMonitorDate = Date()

        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                try? await Task.sleep(for: .seconds(self.accrualTickSeconds))
                guard !Task.isCancelled else { return }
                self.monitorTick()
            }
        }
    }

    private func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
        resetCycle()
    }

    private func monitorTick() {
        let now = Date()
        let previousTick = lastMonitorDate ?? now
        // A long gap (sleep the notifications missed, a stalled run loop)
        // must not count as screen time.
        let elapsed = min(max(0, now.timeIntervalSince(previousTick)), accrualTickSeconds * 3)

        defer { updateDebugState() }
        defer { lastMonitorDate = now }

        if banner != nil {
            if !debugIgnoreActivityUntilDismiss && !canCountActiveTimeNow() {
                resetCycle()
            }
            return
        }

        if let snoozeUntil {
            guard now >= snoozeUntil else { return }
            self.snoozeUntil = nil
            duePending = true
        }

        if duePending {
            presentBreakBanner()
            return
        }

        guard canCountActiveTimeNow() else { return }

        activeSecondsAccumulated += elapsed
        if activeSecondsAccumulated >= TimeInterval(validIntervalMinutes() * 60) {
            duePending = true
            presentBreakBanner()
        }
    }

    private func presentBreakBanner(force: Bool = false) {
        guard banner == nil else { return }
        if !force {
            guard canCountActiveTimeNow() else { return }
        }

        let breakSeconds = validBreakDurationSeconds()
        banner = EyeBreakBannerState(
            remainingSeconds: breakSeconds,
            breakDurationSeconds: breakSeconds,
            snoozeMinutes: validSnoozeMinutes()
        )

        pauseMediaIfNeeded()

        if Defaults[.eyeBreakSoundEnabled] {
            playSound(candidates: ["Pop", "Tink", "Glass"])
        }
        updateDebugState()

        countdownTask?.cancel()
        countdownTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, var currentBanner = self.banner else { return }

                if !self.debugIgnoreActivityUntilDismiss && !self.canCountActiveTimeNow() {
                    self.resetCycle()
                    return
                }

                currentBanner.remainingSeconds -= 1

                if currentBanner.remainingSeconds <= 0 {
                    if Defaults[.eyeBreakSoundEnabled] {
                        self.playSound(candidates: ["Hero", "Pop", "Glass"])
                    }
                    self.resetCycle()
                    return
                }
                self.banner = currentBanner
                self.updateDebugState()
            }
        }
    }

    private func handleNonAccruingTransition() {
        if banner != nil {
            resetCycle()
        }
    }

    private func resetCycle() {
        dismissBanner()
        resumeMediaIfNeeded()
        activeSecondsAccumulated = 0
        duePending = false
        snoozeUntil = nil
        debugIgnoreActivityUntilDismiss = false
        lastMonitorDate = Date()
        updateDebugState()
    }

    private func dismissBanner() {
        countdownTask?.cancel()
        countdownTask = nil
        if banner != nil {
            banner = nil
        }
    }

    private func updateDebugState() {
        #if DEBUG
        let accruing = Defaults[.eyeBreakEnabled] && !duePending && banner == nil && canCountActiveTimeNow()
        let state = EyeBreakDebugState(
            activeSecondsAccumulated: Int(activeSecondsAccumulated),
            duePending: duePending,
            isAccruingActiveTime: accruing
        )
        if state != debugState {
            debugState = state
        }
        #endif
    }

    private func validIntervalMinutes() -> Int {
        max(5, Defaults[.eyeBreakIntervalMinutes])
    }

    private func validBreakDurationSeconds() -> Int {
        max(5, Defaults[.eyeBreakDurationSeconds])
    }

    private func validSnoozeMinutes() -> Int {
        max(1, Defaults[.eyeBreakSnoozeMinutes])
    }

    private func canCountActiveTimeNow() -> Bool {
        !isSystemSleeping && !isDisplaySleeping && isSessionActive
    }

    private func pauseMediaIfNeeded() {
        guard Defaults[.eyeBreakPauseMediaOnPopup] else { return }
        guard MusicManager.shared.isPlaying else { return }
        didPauseMediaForReminder = true
        enqueueMediaCommand {
            await MusicManager.shared.pauseAsync()
        }
    }

    private func resumeMediaIfNeeded() {
        guard didPauseMediaForReminder else { return }
        didPauseMediaForReminder = false
        enqueueMediaCommand {
            await MusicManager.shared.playAsync()
        }
    }

    /// Serialises pause/resume so a quick skip can't resume before the pause landed.
    private func enqueueMediaCommand(_ operation: @escaping @MainActor () async -> Void) {
        let previous = mediaCommandTask
        mediaCommandTask = Task { @MainActor in
            _ = await previous?.result
            guard !Task.isCancelled else { return }
            await operation()
        }
    }

    private func playSound(candidates: [String]) {
        for candidate in candidates {
            if let sound = NSSound(named: NSSound.Name(candidate)) {
                sound.play()
                return
            }
        }
    }
}
