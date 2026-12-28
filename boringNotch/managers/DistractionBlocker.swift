//
//  DistractionBlocker.swift
//  boringNotch
//
//  Keeps distracting apps out of the way while a Pomodoro focus session runs.
//
//  Apps are *hidden*, not quit or prevented from launching. Hiding is
//  reversible, loses no work and works inside the App Sandbox; the user can
//  always bring the app straight back. It is a nudge, not a lock.
//

import AppKit
import Combine
import Defaults

@MainActor
final class DistractionBlocker: ObservableObject {
    static let shared = DistractionBlocker()

    /// Whether blocking is currently enforced.
    @Published private(set) var isActive = false
    /// How many times a blocked app was pushed aside this session.
    @Published private(set) var interruptionsBlocked = 0

    private var blocklist = DistractionBlocklist()
    private var focusRunning = false
    private var activationObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        // Toggling blocking or editing the list mid-session takes effect immediately;
        // turning the timer off stops blocking.
        Defaults.publisher(keys: .enablePomodoro, .pomodoroBlockApps, .pomodoroBlockedApps, options: [])
            .sink { [weak self] in
                Task { @MainActor in self?.apply() }
            }
            .store(in: &cancellables)
    }

    static func blocklistFromDefaults() -> DistractionBlocklist {
        DistractionBlocklist(
            apps: Set(Defaults[.pomodoroBlockedApps].map { BlockedApp(bundleID: $0) }),
            blockApps: Defaults[.pomodoroBlockApps]
        )
    }

    /// Called by the Pomodoro timer whenever its phase or run state changes.
    /// Blocking is only ever enforced during a running focus phase; breaks and
    /// pauses are when the user is allowed to be distracted.
    func setFocusRunning(_ running: Bool) {
        guard running != focusRunning else { return }
        focusRunning = running
        apply()
    }

    private func apply() {
        blocklist = Self.blocklistFromDefaults()
        let shouldBlock = focusRunning && Defaults[.enablePomodoro] && !blocklist.isEmpty
        guard shouldBlock else {
            stop()
            return
        }
        if !isActive {
            isActive = true
            interruptionsBlocked = 0
            startObservingAppActivation()
        }
        hideRunningBlockedApps()
    }

    private func stop() {
        isActive = false
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    private func startObservingAppActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.hideIfBlocked(app) else { return }
                self.interruptionsBlocked += 1
            }
        }
    }

    /// Puts away blocked apps that were already open when the session started
    /// or the list changed.
    private func hideRunningBlockedApps() {
        for app in NSWorkspace.shared.runningApplications where !app.isHidden {
            hideIfBlocked(app)
        }
    }

    @discardableResult
    private func hideIfBlocked(_ app: NSRunningApplication) -> Bool {
        guard let bundleID = app.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier,
              blocklist.shouldBlockApp(bundleID: bundleID)
        else { return false }
        return app.hide()
    }
}
