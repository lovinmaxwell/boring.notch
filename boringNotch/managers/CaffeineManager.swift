import Foundation
import IOKit.pwr_mgt
import Defaults

@MainActor
final class CaffeineManager: ObservableObject {
    static let shared = CaffeineManager()

    @Published private(set) var isActive: Bool = false
    /// When a timed session (PR 1245's duration menu) or the safety timeout ends it.
    @Published private(set) var endDate: Date?

    private var assertionID: IOPMAssertionID = .init(0)
    private var hasAssertion: Bool = false
    private var safetyTimer: Timer?
    private var batteryObserverID: Int?

    private init() {
        setupBatteryObserver()
    }

    /// Keeps the display awake for `duration`, or until the safety timeout if that is sooner.
    func activate(for duration: TimeInterval) {
        activate()
        guard hasAssertion else { return }
        startTimer(seconds: min(duration, safetyTimeout ?? duration))
    }

    func activate() {
        guard !hasAssertion else { return }

        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Boring Notch Keep Awake" as CFString,
            &id
        )

        guard result == kIOReturnSuccess else { return }

        assertionID = id
        hasAssertion = true
        isActive = true
        startSafetyTimer()
    }

    func deactivate() {
        guard hasAssertion else { return }

        IOPMAssertionRelease(assertionID)
        assertionID = IOPMAssertionID(0)
        hasAssertion = false
        isActive = false

        safetyTimer?.invalidate()
        safetyTimer = nil
        endDate = nil
    }

    func toggle() {
        isActive ? deactivate() : activate()
    }

    /// The configured safety timeout, or nil when it is set to Never.
    private var safetyTimeout: TimeInterval? {
        let timeout = Defaults[.caffeineSafetyTimeout].rawValue
        return timeout > 0 ? timeout : nil
    }

    private func startSafetyTimer() {
        safetyTimer?.invalidate()
        safetyTimer = nil
        endDate = nil
        guard let safetyTimeout else { return }
        startTimer(seconds: safetyTimeout)
    }

    private func startTimer(seconds: TimeInterval) {
        safetyTimer?.invalidate()
        endDate = Date().addingTimeInterval(seconds)
        safetyTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.deactivate()
            }
        }
    }

    private func setupBatteryObserver() {
        batteryObserverID = BatteryActivityManager.shared.addObserver { [weak self] event in
            // BatteryActivityManager dispatches observer calls on DispatchQueue.main
            guard case .batteryLevelChanged(let level) = event else { return }
            MainActor.assumeIsolated {
                self?.checkBatteryThreshold(level: level)
            }
        }
    }

    private func checkBatteryThreshold(level: Float) {
        guard isActive, !BatteryStatusViewModel.shared.isPluggedIn else { return }
        if level <= Float(Defaults[.caffeineLowBatteryCutoff]) {
            deactivate()
        }
    }

    deinit {
        if let id = batteryObserverID {
            BatteryActivityManager.shared.removeObserver(byId: id)
        }
        // Release assertion directly — deinit may not be on main thread
        if hasAssertion {
            IOPMAssertionRelease(assertionID)
        }
    }
}
