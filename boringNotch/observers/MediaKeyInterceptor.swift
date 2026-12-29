//
//  MediaKeyInterceptor.swift
//  boringNotch
//
//  Created by Alexander on 2025-11-23.

import Foundation
import AppKit
import ApplicationServices
import Defaults
import AVFoundation

private let kSystemDefinedEventType = CGEventType(rawValue: 14)!

enum MediaKeyKind: Int {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
    case keyboardBrightnessUp = 21
    case keyboardBrightnessDown = 22

    /// Display brightness keys of Bluetooth and other external Apple keyboards (and
    /// Universal Control) arrive as plain key events with these keycodes instead of, or
    /// next to, the `NX_SYSDEFINED` special-key event.
    init?(brightnessKeycode: Int64) {
        switch brightnessKeycode {
        case 144: self = .brightnessUp
        case 145: self = .brightnessDown
        default: return nil
        }
    }
}

struct MediaKeyModifiers: OptionSet, Equatable {
    let rawValue: Int
    static let option = Self(rawValue: 1 << 0)
    static let shift = Self(rawValue: 1 << 1)
    static let command = Self(rawValue: 1 << 2)

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    init(cgFlags: CGEventFlags) {
        var modifiers: Self = []
        if cgFlags.contains(.maskAlternate) { modifiers.insert(.option) }
        if cgFlags.contains(.maskShift) { modifiers.insert(.shift) }
        if cgFlags.contains(.maskCommand) { modifiers.insert(.command) }
        self = modifiers
    }
}

/// Pairs the two legs some keyboards send for one display-brightness press: the
/// `NX_SYSDEFINED` special key and the plain key event with keycode 144/145. Whichever
/// leg the keyboard sends, exactly one adjustment happens per press.
struct BrightnessKeyLegPairing: Equatable {
    /// A keycode leg this close to a special-key press belongs to that press (or to the
    /// same held key's repeats).
    static let twinWindow: TimeInterval = 0.5
    /// How long a keycode leg waits for a special-key twin before acting itself.
    static let fallbackDelay: Duration = .milliseconds(60)

    private var lastSpecialKeyDown: TimeInterval = -.infinity
    private(set) var specialKeyDowns: UInt64 = 0

    mutating func noteSpecialKeyDown(at time: TimeInterval) {
        lastSpecialKeyDown = time
        specialKeyDowns &+= 1
    }

    /// True when a keycode leg arriving at `time` is the twin of a special-key press
    /// that was already handled.
    func keycodeIsTwin(at time: TimeInterval) -> Bool {
        time - lastSpecialKeyDown <= Self.twinWindow
    }

    /// True when no special-key press arrived since the keycode leg took `ticket`
    /// (`specialKeyDowns` at the time), so the keycode leg is the only one.
    func keycodeShouldAct(ticket: UInt64) -> Bool {
        ticket == specialKeyDowns
    }
}

/// Run loop of the thread the key-event tap runs on. Every key press on the Mac waits
/// for that tap, so it must not wait behind work on the main thread.
private enum KeyEventTapThread {
    nonisolated(unsafe) static let runLoop: CFRunLoop = {
        final class Box: @unchecked Sendable { var runLoop: CFRunLoop? }
        let box = Box()
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.runLoop = CFRunLoopGetCurrent()
            // A port keeps the run loop alive while no tap source is installed.
            RunLoop.current.add(NSMachPort(), forMode: .common)
            ready.signal()
            while true { CFRunLoopRun() }
        }
        thread.name = "boringNotch.media-key-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return box.runLoop!
    }()
}

enum MediaKeyDisposition: Equatable {
    case handle
    case passThrough
}

struct MediaKeyPolicy {
    static func disposition(
        for key: MediaKeyKind, modifiers: MediaKeyModifiers,
        replacementEnabled: Bool, selectedSource: OSDControlSource,
        volumeSupported: Bool, brightnessSupported: Bool, backlightSupported: Bool
    ) -> MediaKeyDisposition {
        guard replacementEnabled else { return .passThrough }
        if modifiers.contains(.command) {
            switch key {
            case .soundUp, .soundDown, .mute:
                return .passThrough
            case .brightnessUp, .brightnessDown:
                return backlightSupported ? .handle : .passThrough
            case .keyboardBrightnessUp, .keyboardBrightnessDown:
                break
            }
        }
        switch key {
        case .soundUp, .soundDown, .mute:
            return selectedSource == .builtin && volumeSupported ? .handle : .passThrough
        case .brightnessUp, .brightnessDown:
            return selectedSource == .builtin && brightnessSupported ? .handle : .passThrough
        case .keyboardBrightnessUp, .keyboardBrightnessDown:
            return backlightSupported ? .handle : .passThrough
        }
    }

    /// Key presses per full volume or brightness range offered in Settings.
    /// 16 matches macOS; finer values serve users who previously relied on
    /// third-party tools for half or quarter steps.
    static let supportedStepCounts = [16, 32, 64]

    static func stepDivisor(modifiers: MediaKeyModifiers) -> Float {
        modifiers.contains([.option, .shift]) ? 4 : 1
    }

    /// Size of one key press as a fraction of the full range. Option+Shift keeps
    /// the native quarter step relative to the configured step.
    static func stepSize(stepCount: Int, modifiers: MediaKeyModifiers) -> Float {
        1 / Float(max(stepCount, 1)) / stepDivisor(modifiers: modifiers)
    }

    /// One feedback sound per physical press: auto-repeat key-downs while the
    /// key is held stay silent, as does the key-up.
    static func shouldPlayVolumeFeedback(
        preferenceEnabled: Bool, modifiers: MediaKeyModifiers, isRepeat: Bool
    ) -> Bool {
        !isRepeat && preferenceEnabled != modifiers.contains(.shift)
    }
}

struct MediaKeyTapLifecycle: Equatable {
    private(set) var generation: UInt64 = 0
    private(set) var desiredEnabled = false

    mutating func beginStart() -> UInt64 {
        generation &+= 1
        desiredEnabled = true
        return generation
    }

    mutating func stop() {
        generation &+= 1
        desiredEnabled = false
    }

    func acceptsCompletion(generation: UInt64) -> Bool {
        desiredEnabled && self.generation == generation
    }
}

final class MediaKeyInterceptor {
    static let shared = MediaKeyInterceptor()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// Tap on key-down/up events for the brightness keycodes 144/145, run on
    /// `KeyEventTapThread` so ordinary typing never waits for the main thread.
    private var keyEventTap: CFMachPort?
    private var keyRunLoopSource: CFRunLoopSource?
    private var brightnessLegs = BrightnessKeyLegPairing()
    /// Brightness keycode legs whose key-down was consumed, so the key-up is consumed too.
    private var consumedBrightnessKeycodes: Set<MediaKeyKind> = []
    private var audioPlayer: AVAudioPlayer?
    private var lifecycle = MediaKeyTapLifecycle()
    private var screenObservers: [any NSObjectProtocol] = []
    /// Tracks media keys whose key-down (`0xA`) event was consumed so the matching
    /// key-up (`0xB`) event is also consumed instead of leaking to macOS BezelServices.
    private var consumedKeyDowns: Set<MediaKeyKind> = []
    
    private init() {
        let center = DistributedNotificationCenter.default()
        screenObservers.append(center.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        })
        screenObservers.append(center.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard self != nil else { return }
                BoringViewCoordinator.shared.applyOSDSources()
            }
        })
    }

    private var isTapActive: Bool {
        eventTap != nil && runLoopSource != nil
    }

    // MARK: - Accessibility (via XPC)

    @MainActor func requestAccessibilityAuthorization() {
        XPCHelperClient.shared.requestAccessibilityAuthorization()
    }

    @MainActor func ensureAccessibilityAuthorization(promptIfNeeded: Bool = false) async -> Bool {
        await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: promptIfNeeded)
    }

    // MARK: - Event Tap
    
    @MainActor func start(promptIfNeeded: Bool = false) async {
        let startGeneration = lifecycle.beginStart()
        // Ensure OSD replacement is enabled
        guard Defaults[.osdReplacement] else {
            stop()
            return
        }

        // A live tap already implies authorization (revocation tears it down), so
        // short-circuit before the XPC round trip.
        if isTapActive {
            enableTaps()
            return
        }

        // Only require Accessibility if any selected source uses the built-in controls
        let needsAccessibility = Defaults[.osdBrightnessSource] == .builtin || Defaults[.osdVolumeSource] == .builtin
        if needsAccessibility {
            let authorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
            if !authorized {
                if promptIfNeeded {
                    let granted = await ensureAccessibilityAuthorization(promptIfNeeded: true)
                    guard granted else { return }
                } else {
                    return
                }
            }
        }

        guard lifecycle.acceptsCompletion(generation: startGeneration),
              Defaults[.osdReplacement]
        else { return }

        if isTapActive {
            enableTaps()
            return
        }

        if eventTap != nil || runLoopSource != nil || keyEventTap != nil {
            tearDownTap()
        }

        let mask = CGEventMask(1 << kSystemDefinedEventType.rawValue)
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            // Append so taps installed by other tools (e.g. custom step-size
            // utilities) see media keys first; whatever they consume and apply
            // themselves still reaches the OSD through the level observers.
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, cgEvent, userInfo in
                guard let userInfo else { return Unmanaged.passRetained(cgEvent) }
                let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()

                return MainActor.assumeIsolated {
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        guard AXIsProcessTrusted() else {
                            interceptor.stop()
                            return nil
                        }
                        interceptor.reenableEventTaps(after: type)
                        return nil
                    }
                    return interceptor.handleEvent(cgEvent)
                }
            },
            userInfo: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        )
        
        if let eventTap {
            runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
            if let runLoopSource {
                CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            }
            CGEvent.tapEnable(tap: eventTap, enable: true)
        } else {
            Log.osd.error("⚠️ [MediaKeyInterceptor] Failed to create media-key event tap")
            return
        }

        createKeyEventTap()
    }

    @MainActor private func createKeyEventTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
        keyEventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            // Appended for the same reason as the media-key tap above.
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, cgEvent, _ in
                // Runs on KeyEventTapThread: every other key returns at once.
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            let interceptor = MediaKeyInterceptor.shared
                            guard AXIsProcessTrusted() else {
                                interceptor.stop()
                                return
                            }
                            interceptor.reenableEventTaps(after: type)
                        }
                    }
                    return Unmanaged.passUnretained(cgEvent)
                }
                guard type == .keyDown || type == .keyUp,
                      let keyType = MediaKeyKind(
                        brightnessKeycode: cgEvent.getIntegerValueField(.keyboardEventKeycode))
                else { return Unmanaged.passUnretained(cgEvent) }

                let isDown = type == .keyDown
                let modifiers = MediaKeyModifiers(cgFlags: cgEvent.flags)
                let isRepeat = cgEvent.getIntegerValueField(.keyboardEventAutorepeat) != 0
                let consume = DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        MediaKeyInterceptor.shared.handleBrightnessKeycode(
                            keyType, isDown: isDown, isRepeat: isRepeat, modifiers: modifiers)
                    }
                }
                return consume ? nil : Unmanaged.passUnretained(cgEvent)
            },
            userInfo: nil
        )

        guard let keyEventTap else {
            Log.osd.error("⚠️ [MediaKeyInterceptor] Failed to create brightness key event tap")
            return
        }
        keyRunLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, keyEventTap, 0)
        if let keyRunLoopSource {
            CFRunLoopAddSource(KeyEventTapThread.runLoop, keyRunLoopSource, .commonModes)
            CFRunLoopWakeUp(KeyEventTapThread.runLoop)
        }
        CGEvent.tapEnable(tap: keyEventTap, enable: true)
    }

    @MainActor private func enableTaps() {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
        if let keyEventTap { CGEvent.tapEnable(tap: keyEventTap, enable: true) }
    }

    @MainActor func stop() {
        lifecycle.stop()
        tearDownTap()
    }

    @MainActor private func tearDownTap() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }

        if let keyEventTap {
            CGEvent.tapEnable(tap: keyEventTap, enable: false)
            CFMachPortInvalidate(keyEventTap)
        }
        if let keyRunLoopSource {
            CFRunLoopRemoveSource(KeyEventTapThread.runLoop, keyRunLoopSource, .commonModes)
        }

        runLoopSource = nil
        eventTap = nil
        keyRunLoopSource = nil
        keyEventTap = nil
        consumedKeyDowns.removeAll()
        consumedBrightnessKeycodes.removeAll()
    }

    @MainActor private func reenableEventTaps(after type: CGEventType) {
        guard lifecycle.desiredEnabled, Defaults[.osdReplacement] else { return }
        guard eventTap != nil else { return }
        enableTaps()

        let reason: String
        switch type {
        case .tapDisabledByTimeout:
            reason = "timeout"
        case .tapDisabledByUserInput:
            reason = "user input"
        default:
            reason = "unknown reason"
        }

        Log.osd.debug("ℹ️ [MediaKeyInterceptor] Re-enabled media-key event taps after \(reason)")
    }

    // MARK: - Event Handling

    @MainActor private func handleEvent(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        // Ensure the CGEvent has a valid type before converting to NSEvent
        guard cgEvent.type != .null else {
            return Unmanaged.passUnretained(cgEvent)
        }

        guard let nsEvent = NSEvent(cgEvent: cgEvent),
              nsEvent.type == .systemDefined,
              nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(cgEvent)
        }

        let data1 = nsEvent.data1
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        let stateByte = ((data1 & 0xFF00) >> 8)
        let isRepeat = (data1 & 0x1) != 0

        // 0xA = key down (including key repeat), 0xB = key up.
        guard stateByte == 0xA || stateByte == 0xB,
              let keyType = MediaKeyKind(rawValue: keyCode) else {
            return Unmanaged.passUnretained(cgEvent)
        }

        if stateByte == 0xB {
            // Consume key-up if Boring Notch consumed the corresponding key-down;
            // otherwise macOS plays its native volume feedback chime on key release.
            if consumedKeyDowns.remove(keyType) != nil {
                return nil
            }
            return Unmanaged.passUnretained(cgEvent)
        }

        if keyType == .brightnessUp || keyType == .brightnessDown {
            brightnessLegs.noteSpecialKeyDown(at: ProcessInfo.processInfo.systemUptime)
        }

        let flags = nsEvent.modifierFlags
        var modifiers: MediaKeyModifiers = []
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        guard disposition(for: keyType, modifiers: modifiers) == .handle else {
            consumedKeyDowns.remove(keyType)
            return Unmanaged.passUnretained(cgEvent)
        }

        consumedKeyDowns.insert(keyType)
        perform(keyType, modifiers: modifiers, isRepeat: isRepeat)
        return nil
    }

    /// Handles the plain key-event leg (keycode 144/145) of a display-brightness press.
    /// Returns true to consume the event. External keyboards may send only this leg, in
    /// which case it acts after a short wait for a special-key twin; keyboards that send
    /// both legs are handled once, by whichever leg the pairing assigns.
    @MainActor private func handleBrightnessKeycode(
        _ keyType: MediaKeyKind, isDown: Bool, isRepeat: Bool, modifiers: MediaKeyModifiers
    ) -> Bool {
        guard isDown else {
            return consumedBrightnessKeycodes.remove(keyType) != nil
        }
        guard disposition(for: keyType, modifiers: modifiers) == .handle else {
            consumedBrightnessKeycodes.remove(keyType)
            return false
        }
        consumedBrightnessKeycodes.insert(keyType)

        guard !brightnessLegs.keycodeIsTwin(at: ProcessInfo.processInfo.systemUptime) else {
            return true
        }
        let ticket = brightnessLegs.specialKeyDowns
        Task { @MainActor in
            try? await Task.sleep(for: BrightnessKeyLegPairing.fallbackDelay)
            guard self.keyEventTap != nil,
                  self.brightnessLegs.keycodeShouldAct(ticket: ticket)
            else { return }
            self.perform(keyType, modifiers: modifiers, isRepeat: isRepeat)
        }
        return true
    }

    @MainActor private func disposition(
        for keyType: MediaKeyKind, modifiers: MediaKeyModifiers
    ) -> MediaKeyDisposition {
        // Determine which source is selected for this control (brightness/volume/keyboard)
        let selectedSource: OSDControlSource = {
            switch keyType {
            case .soundUp, .soundDown, .mute:
                return Defaults[.osdVolumeSource]
            case .brightnessUp, .brightnessDown:
                return Defaults[.osdBrightnessSource]
            case .keyboardBrightnessUp, .keyboardBrightnessDown:
                return .builtin
            }
        }()

        let volumeSupported = keyType == .mute
            ? VolumeManager.shared.canToggleMute || VolumeManager.shared.canAdjustVolume
            : VolumeManager.shared.canAdjustVolume
        return MediaKeyPolicy.disposition(
            for: keyType, modifiers: modifiers,
            replacementEnabled: Defaults[.osdReplacement], selectedSource: selectedSource,
            volumeSupported: volumeSupported,
            brightnessSupported: BrightnessManager.shared.canAdjustBrightness,
            backlightSupported: KeyboardBacklightManager.shared.canAdjustBrightness)
    }

    @MainActor private func perform(_ keyType: MediaKeyKind, modifiers: MediaKeyModifiers, isRepeat: Bool) {
        // Handle option key action (without shift)
        if modifiers.contains(.option) && !modifiers.contains(.shift),
           isRepeat || handleOptionAction(for: keyType, command: modifiers.contains(.command)) {
            return
        }
        handleKeyPress(keyType: keyType, modifiers: modifiers, isRepeat: isRepeat)
    }

    @MainActor private func handleOptionAction(for keyType: MediaKeyKind, command: Bool) -> Bool {
        let action = Defaults[.optionKeyAction]

        switch action {
        case .openSettings:
            openSystemSettings(for: keyType, command: command)
            return true
        case .showOSD:
            showOSD(for: keyType, command: command)
            return true
        case .none:
            return true
        }
    }

    private func prepareAudioPlayerIfNeeded() {
        guard audioPlayer == nil else { return }

        let defaultPath = "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff"
        if FileManager.default.fileExists(atPath: defaultPath) {
            do {
                audioPlayer = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: defaultPath))
                Log.osd.debug("🔊 [MediaKeyInterceptor] Loaded default Bezel audio from: \(defaultPath)")
            } catch {
                Log.osd.error("⚠️ [MediaKeyInterceptor] Failed to init AVAudioPlayer with default path \(defaultPath): \(error.localizedDescription)")
            }
        } else {
            Log.osd.error("⚠️ [MediaKeyInterceptor] Default bezel audio not found at: \(defaultPath)")
        }

        if let player = audioPlayer {
            player.volume = 1.0
            player.numberOfLoops = 0
            player.prepareToPlay()
        }
    }

    private func playFeedbackSound(modifiers: MediaKeyModifiers, isRepeat: Bool) {
        // Single-key lookup — persistentDomain(forName:) materialized the
        // entire NSGlobalDomain on every volume key press.
        let feedback = CFPreferencesCopyAppValue(
            "com.apple.sound.beep.feedback" as CFString,
            kCFPreferencesAnyApplication
        ) as? Int
        guard MediaKeyPolicy.shouldPlayVolumeFeedback(
            preferenceEnabled: feedback == 1, modifiers: modifiers, isRepeat: isRepeat)
        else { return }

        prepareAudioPlayerIfNeeded()
        guard let player = audioPlayer else {
            Log.osd.error("⚠️ [MediaKeyInterceptor] No audio player available to play feedback sound")
            return
        }
        if let url = player.url {
            Log.osd.debug("🔊 [MediaKeyInterceptor] Playing feedback sound from: \(url.path)")
        } else {
            Log.osd.debug("🔊 [MediaKeyInterceptor] Playing feedback sound (no url available for AVAudioPlayer)")
        }
        if player.isPlaying {
            player.stop()
            player.currentTime = 0
        }
        player.play()
    }

    @MainActor private func handleKeyPress(
        keyType: MediaKeyKind, modifiers: MediaKeyModifiers, isRepeat: Bool
    ) {
        let step = MediaKeyPolicy.stepSize(
            stepCount: Defaults[.osdKeyStepCount], modifiers: modifiers)
        let command = modifiers.contains(.command)

        switch keyType {
        case .soundUp:
            Task { @MainActor in
                self.playFeedbackSound(modifiers: modifiers, isRepeat: isRepeat)
                VolumeManager.shared.increase(step: step)
            }
        case .soundDown:
            Task { @MainActor in
                self.playFeedbackSound(modifiers: modifiers, isRepeat: isRepeat)
                VolumeManager.shared.decrease(step: step)
            }
        case .mute:
            Task { @MainActor in
                VolumeManager.shared.toggleMuteAction()
            }
        case .brightnessUp, .keyboardBrightnessUp:
            adjustBrightness(delta: step, keyboard: keyType == .keyboardBrightnessUp || command)
        case .brightnessDown, .keyboardBrightnessDown:
            adjustBrightness(delta: -step, keyboard: keyType == .keyboardBrightnessDown || command)
        }
    }

    private func adjustBrightness(delta: Float, keyboard: Bool) {
        Task { @MainActor in
            if keyboard {
                KeyboardBacklightManager.shared.setRelative(delta: delta)
            } else {
                BrightnessManager.shared.setRelative(delta: delta)
            }
        }
    }

    private func showOSD(for keyType: MediaKeyKind, command: Bool) {
        Task { @MainActor in
            switch keyType {
            case .soundUp, .soundDown, .mute:
                let v = VolumeManager.shared.rawVolume
                BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .volume, value: CGFloat(v))
            case .brightnessUp, .brightnessDown:
                if command {
                    let v = KeyboardBacklightManager.shared.rawBrightness
                    BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .backlight, value: CGFloat(v))
                } else {
                    let v = BrightnessManager.shared.rawBrightness
                    let target = await BrightnessManager.shared.brightnessTargetUUID()
                    BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .brightness, value: CGFloat(v), targetScreenUUID: target)
                }
            case .keyboardBrightnessUp, .keyboardBrightnessDown:
                let v = KeyboardBacklightManager.shared.rawBrightness
                BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .backlight, value: CGFloat(v))
            }
        }
    }

    private func openSystemSettings(for keyType: MediaKeyKind, command: Bool) {
        let urlString: String

        switch keyType {
        case .soundUp, .soundDown, .mute:
            urlString = "x-apple.systempreferences:com.apple.preference.sound"
        case .brightnessUp, .brightnessDown:
            if command {
                urlString = "x-apple.systempreferences:com.apple.preference.keyboard"
            } else {
                urlString = "x-apple.systempreferences:com.apple.preference.displays"
            }
        case .keyboardBrightnessUp, .keyboardBrightnessDown:
            urlString = "x-apple.systempreferences:com.apple.preference.keyboard"
        }

        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}
