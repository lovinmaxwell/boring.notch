//
//  ColourReaderController.swift
//  Notchyard
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Runs a colour reader session: a full-screen page on the built-in display that lights
//  what is held against it while the light sensor reads it. Nothing runs between sessions.
//  Every way out (Escape, Done, an error, sleep, lock, a display change, switching apps,
//  quitting) puts the screen and its brightness back.
//

import AppKit
import Defaults
import KeyboardShortcuts
import os

@MainActor
final class ColourReaderController: ObservableObject {
    static let shared = ColourReaderController()

    enum Mode: Equatable {
        case read
        case calibrate
    }

    enum Phase: Equatable {
        /// The flashing light notice, on a dark page, before the first use.
        case notice
        /// The lit page, waiting for something to be held there.
        case watching
        /// Something is there: a moment to hold still before the scan.
        case holding
        case scanning(ColourScanStep)
        /// The colour fills the screen from the notch.
        case pouring
        /// The reader can't run; says why.
        case unavailable(ColourReaderUnavailable)
    }

    enum Message: Equatable {
        case problem(ColourReadProblem)
        case whiteSet
    }

    /// The pause between noticing something and starting the scan.
    static let holdDuration: TimeInterval = 0.45
    /// How long a message stays before the usual prompt returns.
    static let messageDuration: TimeInterval = 3.5

    @Published private(set) var isOpen = false
    @Published private(set) var phase: Phase = .notice
    @Published private(set) var mode: Mode = .read
    /// The last colour read in this session; it fills the page until the next one.
    @Published private(set) var chip: SampledColor?
    /// The colour pouring in from the notch.
    @Published private(set) var pourColour: SampledColor?
    @Published private(set) var message: Message?
    /// 0 to 1 from "Hold still" to the colour.
    @Published private(set) var progress: Double = 0
    @Published private(set) var copiedText: String?
    /// Colours read in this session, newest first.
    @Published private(set) var sessionEntries: [ColourHistoryEntry] = []
    @Published private(set) var reduceMotion = false
    @Published private(set) var isCalibrated = false
    @Published private(set) var timeline = ColourScanTimeline.standard

    private var session: Session?
    /// Closes every open notch; set at launch by the app delegate, which owns the notches.
    /// (`NSApp.delegate` is SwiftUI's adaptor, not `AppDelegate`, so it can't be looked up.)
    private var closeOpenNotches: @MainActor () -> Void = {}
    private let log = Logger(subsystem: "dev.lovinmaxwell.notchyard", category: "ColourReader")

    private init() {}

    /// Both the Capture tools and the colour reader are switched on.
    static var isFeatureOn: Bool { Defaults[.captureEnabled] && Defaults[.colourReaderEnabled] }

    // MARK: - Launch

    /// Registers the shortcut and puts the brightness back if the app quit mid-session.
    /// `closeOpenNotches` closes the notches when a session starts.
    func installAtLaunch(closeOpenNotches: @escaping @MainActor () -> Void) {
        self.closeOpenNotches = closeOpenNotches
        KeyboardShortcuts.onKeyDown(for: .openColourReader) {
            Task { @MainActor in
                let controller = ColourReaderController.shared
                controller.isOpen ? controller.close() : controller.open()
            }
        }
        ColourReaderBrightnessGuard.repairAfterInterruptedSession(client: XPCHelperClient.shared)
    }

    // MARK: - Opening and closing

    func open(mode: Mode = .read) {
        guard Self.isFeatureOn else { return }
        if isOpen {
            if mode == .calibrate { beginCalibration() }
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.cgDisplayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false }),
              let displayID = screen.cgDisplayID
        else {
            explain(.noBuiltInDisplay)
            return
        }
        let sensor: HIDAmbientLightSensor
        switch HIDAmbientLightSensor.open() {
        case .success(let opened): sensor = opened
        case .failure(let reason):
            explain(reason)
            return
        }

        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        timeline = reduceMotion ? .reducedMotion : .standard
        self.mode = mode
        chip = nil
        pourColour = nil
        message = nil
        progress = 0
        copiedText = nil
        sessionEntries = []
        isCalibrated = ColourReaderCalibration.saved != nil

        // An open notch would block the light right where the object is held, and it would
        // still be open when the reader closes.
        closeOpenNotches()

        let window = ColourReaderWindow(screen: screen, controller: self)
        let session = Session(
            window: window,
            sensor: sensor,
            displayID: displayID,
            screenFrame: screen.frame,
            brightness: ColourReaderBrightnessGuard(client: XPCHelperClient.shared, displayID: displayID)
        )
        self.session = session
        isOpen = true
        phase = Defaults[.colourReaderFlashNoticeAccepted] ? .watching : .notice
        window.lamp.show(0)

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSCursor.setHiddenUntilMouseMoves(true)
        installObservers(session)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        session.timer = timer
        if phase == .watching { startLighting() }
    }

    /// Leaves at once and puts everything back.
    func close() {
        guard let session else { return }
        self.session = nil
        session.timer?.invalidate()
        session.removeObservers()
        session.window.orderOut(nil)
        session.window.contentView = nil
        session.window.close()
        session.brightness.restore()
        isOpen = false
        phase = .notice
        message = nil
        progress = 0
        pourColour = nil
        copiedText = nil
    }

    /// The notice was accepted: light the page.
    func acceptNotice() {
        guard phase == .notice else { return }
        Defaults[.colourReaderFlashNoticeAccepted] = true
        phase = .watching
        startLighting()
    }

    /// Space, or the button: measure now, whatever the detector thinks.
    func measureNow() {
        guard let session, phase == .watching else { return }
        session.measureNow = true
    }

    /// Next reading is white paper, saved as this Mac's white.
    func beginCalibration() {
        guard let session, phase == .watching else { return }
        if mode == .calibrate {
            mode = .read
            return
        }
        // A colour on the page goes back to white: one change of light.
        if chip != nil {
            let now = Self.now
            guard session.limiter.canChange(at: now) else { return }
            session.limiter.record(at: now)
            chip = nil
            session.detector.relearn(at: now, cooldown: 1)
        }
        mode = .calibrate
        message = nil
    }

    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copiedText = text
        session?.copiedUntil = Self.now + 2
    }

    /// Ends the session and shows every colour.
    func showYourColours() {
        close()
        YourColoursWindow.show()
    }

    // MARK: - The session

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func startLighting() {
        guard let session else { return }
        let now = Self.now
        session.limiter.record(at: now)
        session.window.lamp.show(1)
        session.litAt = now
        session.detector.relearn(at: now, cooldown: 1)
        session.brightness.begin()
    }

    private func tick() {
        guard let session else { return }
        let now = Self.now
        let reading = session.sensor.read()
        let brightnessLevel = session.brightness.level.map(Double.init)
        // A missing sensor matters once the page is lit; a colourless one on the white page.
        if let problem = session.health.note(reading, at: now, litAt: session.litAt, brightness: brightnessLevel),
           problem == .sensorLost || (phase == .watching && chip == nil) {
            switch phase {
            case .notice, .unavailable: break
            default:
                fail(problem)
                return
            }
        }
        if let until = session.messageUntil, now > until {
            message = nil
            session.messageUntil = nil
        }
        if let until = session.copiedUntil, now > until {
            copiedText = nil
            session.copiedUntil = nil
        }
        session.brightness.refreshIfDue(at: now)

        switch phase {
        case .notice, .unavailable:
            return

        case .watching:
            guard let reading else { return }
            if session.measureNow {
                session.measureNow = false
                beginHold(at: now, lock: nil)
            } else if let lock = session.detector.watch(reading.y, at: now) {
                beginHold(at: now, lock: lock)
            }

        case .holding:
            progress = min(Self.holdDuration, now - session.holdStart) / totalDuration
            if let lock = session.holdLock, let reading, session.detector.shouldCancelHold(lock, y: reading.y) {
                phase = .watching
                progress = 0
                return
            }
            if now - session.holdStart >= Self.holdDuration, session.limiter.canChange(at: now) {
                startScan(at: now)
            }

        case .scanning:
            guard var sequencer = session.sequencer else { return }
            let frame = sequencer.advance(to: now, limiter: &session.limiter)
            session.sequencer = sequencer
            session.window.lamp.show(frame.lamp)
            if phase != .scanning(frame.step) { phase = .scanning(frame.step) }
            progress = (Self.holdDuration + frame.progress * timeline.steps.reduce(0, +)) / totalDuration
            if frame.sampling, let reading { session.samples.append(reading, for: frame.step) }
            if frame.step == .done { finishScan(at: now) }

        case .pouring:
            if now - session.pourStart >= timeline.pour {
                // The detector stays disarmed from the scan until the object is taken away.
                chip = pourColour
                pourColour = nil
                phase = .watching
            }
        }
    }

    private var totalDuration: TimeInterval { Self.holdDuration + timeline.steps.reduce(0, +) }

    private func beginHold(at now: TimeInterval, lock: ColourPresenceDetector.Lock?) {
        guard let session else { return }
        session.holdStart = now
        session.holdLock = lock
        message = nil
        session.messageUntil = nil
        progress = 0
        phase = .holding
    }

    private func startScan(at now: TimeInterval) {
        guard let session else { return }
        session.limiter.record(at: now)
        session.sequencer = ColourScanSequencer(start: now, timeline: timeline, peak: session.window.lamp.peak)
        session.samples = ColourScanSamples()
        phase = .scanning(.firstWhite)
    }

    private func finishScan(at now: TimeInterval) {
        guard let session else { return }
        let samples = session.samples
        let brightness = session.brightness.level.map(Double.init)
        session.sequencer = nil
        session.window.lamp.show(1)
        progress = 0
        session.detector.disarm(at: now)
        phase = .watching

        switch mode {
        case .calibrate:
            switch ColourScanEvaluator.calibration(samples, brightness: brightness) {
            case .success(let white):
                ColourReaderCalibration.save(white)
                isCalibrated = true
                mode = .read
                show(.whiteSet, at: now)
                logScan(samples, brightness: brightness, outcome: "white set")
            case .failure(let problem):
                show(.problem(problem), at: now)
                logScan(samples, brightness: brightness, outcome: "calibration: \(problem)")
            }

        case .read:
            let white = ColourReaderCalibration.white
            switch ColourScanEvaluator.evaluate(samples, white: white, brightness: brightness) {
            case .problem(let problem):
                show(.problem(problem), at: now)
                logScan(samples, brightness: brightness, outcome: "\(problem)")
            case .reading(let reading):
                let colour = ColourReaderMath.srgb(bounced: reading.bounced, white: white).colour
                let entry = ColourHistoryStore.shared.add(colour, source: .object, calibrated: isCalibrated)
                sessionEntries.insert(entry, at: 0)
                copy(colour.string(for: Defaults[.captureColorFormat]))
                chip = nil
                pourColour = colour
                session.pourStart = now
                phase = .pouring
                logScan(samples, brightness: brightness, outcome: colour.hex)
            }
        }
    }

    private func show(_ message: Message, at now: TimeInterval) {
        self.message = message
        session?.messageUntil = now + Self.messageDuration
    }

    private func fail(_ reason: ColourReaderUnavailable) {
        guard let session else { return }
        session.sequencer = nil
        session.window.lamp.show(0)
        session.brightness.restore()
        progress = 0
        phase = .unavailable(reason)
    }

    /// Without the built-in screen there is nowhere to show the reader, so this says why in
    /// an alert.
    private func explain(_ reason: ColourReaderUnavailable) {
        let text = ColourReaderText.unavailable(reason)
        let alert = NSAlert()
        alert.messageText = text.title
        alert.informativeText = text.detail
        alert.alertStyle = .informational
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func logScan(_ samples: ColourScanSamples, brightness: Double?, outcome: String) {
        let first = ColourXYZ.mean(samples.firstWhite), black = ColourXYZ.mean(samples.black)
        let second = ColourXYZ.mean(samples.secondWhite)
        log.debug("""
            scan: brightness \(brightness ?? -1, privacy: .public), \
            white \(first.x, privacy: .public) \(first.y, privacy: .public) \(first.z, privacy: .public) / \
            \(second.x, privacy: .public) \(second.y, privacy: .public) \(second.z, privacy: .public), \
            black \(black.x, privacy: .public) \(black.y, privacy: .public) \(black.z, privacy: .public), \
            samples \(samples.firstWhite.count, privacy: .public)/\(samples.black.count, privacy: .public)/\(samples.secondWhite.count, privacy: .public), \
            \(outcome, privacy: .public)
            """)
    }

    // MARK: - Keys and events

    /// Returns whether the key was the reader's.
    func handleKey(_ event: NSEvent) -> Bool {
        guard isOpen else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.keyCode == 53 {  // Escape: always leaves at once
            close()
            return true
        }
        if event.modifierFlags.contains(.command) {
            switch key {
            case "w", "q": close()
            case "c": if let chip { copy(chip.string(for: Defaults[.captureColorFormat])) }
            default: return false
            }
            return true
        }
        switch phase {
        case .notice:
            if event.keyCode == 36 || event.keyCode == 76 || key == " " { acceptNotice() }
        case .unavailable:
            if event.keyCode == 36 || event.keyCode == 76 { close() }
        default:
            if key == " " { measureNow() } else if key == "w" { beginCalibration() }
        }
        return true
    }

    private func installObservers(_ session: Session) {
        session.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { ColourReaderController.shared.handleKey(event) }
            return handled ? nil : event
        }
        // Delivered on the main queue, so the session ends before the event goes on (before
        // the app quits, the Mac sleeps or the screen locks).
        let closeNow: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated { ColourReaderController.shared.close() }
        }
        let app = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSApplication.willTerminateNotification] {
            session.observe(app, name, closeNow)
        }
        session.observe(app, NSApplication.didChangeScreenParametersNotification) { _ in
            // The screen's HDR range changes with every scan and posts this too, so only a
            // built-in screen that is gone or resized ends the session.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                ColourReaderController.shared.checkScreen()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            session.observe(workspace, name, closeNow)
        }
        session.observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"), closeNow)
    }

    private func checkScreen() {
        guard let session else { return }
        let builtIn = NSScreen.screens.first { $0.cgDisplayID == session.displayID }
        if builtIn?.frame != session.screenFrame { close() }
    }
}

// MARK: - Session state

@MainActor
private final class Session {
    let window: ColourReaderWindow
    let sensor: HIDAmbientLightSensor
    let displayID: CGDirectDisplayID
    let screenFrame: NSRect
    let brightness: ColourReaderBrightnessGuard

    var timer: Timer?
    var keyMonitor: Any?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    var detector = ColourPresenceDetector()
    var limiter = LightChangeLimiter()
    var sequencer: ColourScanSequencer?
    var samples = ColourScanSamples()
    var measureNow = false
    var holdStart: TimeInterval = 0
    var holdLock: ColourPresenceDetector.Lock?
    var pourStart: TimeInterval = 0
    var litAt: TimeInterval?
    var health = ColourSensorHealth()
    var messageUntil: TimeInterval?
    var copiedUntil: TimeInterval?

    init(window: ColourReaderWindow, sensor: HIDAmbientLightSensor, displayID: CGDirectDisplayID,
         screenFrame: NSRect, brightness: ColourReaderBrightnessGuard) {
        self.window = window
        self.sensor = sensor
        self.displayID = displayID
        self.screenFrame = screenFrame
        self.brightness = brightness
    }

    func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping @Sendable (Notification) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: handler)))
    }

    func removeObservers() {
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers.removeAll()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

// MARK: - Brightness

/// Raises the built-in display to at least `minimum` for a session through the app's
/// brightness helper, and puts the user's level back afterwards. True Tone is left alone: it
/// adapts over several seconds, much slower than a scan, and switching it would need another
/// private framework in the helper.
@MainActor
final class ColourReaderBrightnessGuard {
    /// Below about half the screen can't light the object; this leaves a margin.
    static let minimum: Float = 0.6

    private let client: any BrightnessHardwareControlling
    private let displayID: CGDirectDisplayID
    private var original: Float?
    private var beginTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var lastRefresh: TimeInterval = 0
    private var ended = false
    /// The brightness setting, 0 to 1, when known.
    private(set) var level: Float?

    init(client: any BrightnessHardwareControlling, displayID: CGDirectDisplayID) {
        self.client = client
        self.displayID = displayID
    }

    func begin() {
        guard beginTask == nil else { return }
        beginTask = Task { @MainActor [weak self] in
            guard let self, let current = await client.currentScreenBrightness(displayID: displayID)?.brightness else { return }
            level = current
            guard !ended, current < Self.minimum else { return }
            original = current
            Defaults[.colourReaderBrightnessToRestore] = Double(current)
            if let result = await client.setScreenBrightness(Self.minimum, displayID: displayID) {
                level = result.brightness
            }
        }
    }

    /// Reads the level about once a second, so a screen turned down mid-session is noticed.
    func refreshIfDue(at now: TimeInterval) {
        guard !ended, refreshTask == nil, now - lastRefresh >= 1 else { return }
        lastRefresh = now
        refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if let result = await client.currentScreenBrightness(displayID: displayID) { level = result.brightness }
            refreshTask = nil
        }
    }

    func restore() {
        guard !ended else { return }
        ended = true
        refreshTask?.cancel()
        let pending = beginTask
        Task { @MainActor [self] in
            await pending?.value
            guard let original else { return }
            if await client.setScreenBrightness(original, displayID: displayID) != nil {
                Defaults[.colourReaderBrightnessToRestore] = nil
            }
        }
    }

    /// The app quit or crashed with the brightness raised: put it back at the next launch.
    static func repairAfterInterruptedSession(client: any BrightnessHardwareControlling) {
        guard let value = Defaults[.colourReaderBrightnessToRestore] else { return }
        guard let displayID = NSScreen.screens.compactMap(\.cgDisplayID).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return }
        Task { @MainActor in
            if await client.setScreenBrightness(Float(value), displayID: displayID) != nil {
                Defaults[.colourReaderBrightnessToRestore] = nil
            }
        }
    }
}
