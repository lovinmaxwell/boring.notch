import XCTest
@testable import boringNotch

final class MediaKeyPolicyTests: XCTestCase {
    func testDisabledAndUnsupportedControlsPassThrough() {
        XCTAssertEqual(disposition(.soundUp, enabled: false), .passThrough)
        XCTAssertEqual(disposition(.soundUp, volume: false), .passThrough)
        XCTAssertEqual(disposition(.brightnessUp, brightness: false), .passThrough)
        XCTAssertEqual(disposition(.keyboardBrightnessUp, backlight: false), .passThrough)
    }

    func testSelectedProviderOwnsAction() {
        XCTAssertEqual(disposition(.soundUp, source: .builtin), .handle)
        XCTAssertEqual(disposition(.soundUp, source: .betterDisplay), .passThrough)
        XCTAssertEqual(disposition(.brightnessUp, source: .lunar), .passThrough)
    }

    func testCommandVolumePassesThroughAndCommandBrightnessIsExplicitBacklight() {
        XCTAssertEqual(disposition(.soundUp, modifiers: .command), .passThrough)
        XCTAssertEqual(disposition(.mute, modifiers: .command), .passThrough)
        XCTAssertEqual(
            disposition(.brightnessUp, modifiers: .command, source: .betterDisplay),
            .handle)
        XCTAssertEqual(
            disposition(
                .brightnessUp, modifiers: .command, source: .betterDisplay,
                backlight: false),
            .passThrough)
    }

    func testNativeShiftFeedbackTable() {
        let cases: [(preference: Bool, shift: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, true),
            (true, false, true),
            (true, true, false),
        ]
        for item in cases {
            let modifiers: MediaKeyModifiers = item.shift ? .shift : []
            XCTAssertEqual(
                MediaKeyPolicy.shouldPlayVolumeFeedback(
                    preferenceEnabled: item.preference, modifiers: modifiers, isRepeat: false),
                item.expected)
        }
    }

    func testAutoRepeatKeyDownsPlayNoFeedback() {
        XCTAssertFalse(
            MediaKeyPolicy.shouldPlayVolumeFeedback(
                preferenceEnabled: true, modifiers: [], isRepeat: true))
        XCTAssertFalse(
            MediaKeyPolicy.shouldPlayVolumeFeedback(
                preferenceEnabled: false, modifiers: .shift, isRepeat: true))
    }

    func testStepSizeFollowsConfiguredStepCount() {
        XCTAssertEqual(MediaKeyPolicy.stepSize(stepCount: 16, modifiers: []), 1.0 / 16)
        XCTAssertEqual(MediaKeyPolicy.stepSize(stepCount: 32, modifiers: []), 1.0 / 32)
        XCTAssertEqual(MediaKeyPolicy.stepSize(stepCount: 32, modifiers: [.option, .shift]), 1.0 / 128)
        XCTAssertEqual(MediaKeyPolicy.stepSize(stepCount: 0, modifiers: []), 1)
    }

    func testNormalAndFineStepModifiersRemainDistinct() {
        XCTAssertEqual(MediaKeyPolicy.stepDivisor(modifiers: []), 1)
        XCTAssertEqual(MediaKeyPolicy.stepDivisor(modifiers: .option), 1)
        XCTAssertEqual(MediaKeyPolicy.stepDivisor(modifiers: [.option, .shift]), 4)
    }

    func testStopInvalidatesAsynchronousStartCompletionAndReenable() {
        var lifecycle = MediaKeyTapLifecycle()
        let first = lifecycle.beginStart()
        lifecycle.stop()
        XCTAssertFalse(lifecycle.acceptsCompletion(generation: first))
        XCTAssertFalse(lifecycle.desiredEnabled)

        let second = lifecycle.beginStart()
        XCTAssertTrue(lifecycle.acceptsCompletion(generation: second))
        XCTAssertFalse(lifecycle.acceptsCompletion(generation: first))
    }

    func testExternalKeyboardBrightnessKeycodesMapToDisplayBrightness() {
        XCTAssertEqual(MediaKeyKind(brightnessKeycode: 144), .brightnessUp)
        XCTAssertEqual(MediaKeyKind(brightnessKeycode: 145), .brightnessDown)
        // F14/F15 are real function keys users rebind; never hijack them.
        XCTAssertNil(MediaKeyKind(brightnessKeycode: 107))
        XCTAssertNil(MediaKeyKind(brightnessKeycode: 113))
        XCTAssertNil(MediaKeyKind(brightnessKeycode: 2))
    }

    func testKeycodeModifiersMatchSpecialKeyModifiers() {
        XCTAssertEqual(MediaKeyModifiers(cgFlags: []), [])
        XCTAssertEqual(
            MediaKeyModifiers(cgFlags: [.maskAlternate, .maskShift, .maskCommand]),
            [.option, .shift, .command])
        XCTAssertEqual(MediaKeyModifiers(cgFlags: [.maskSecondaryFn, .maskControl]), [])
    }

    func testKeycodeOnlyKeyboardActsOnEveryPress() {
        let legs = BrightnessKeyLegPairing()
        XCTAssertFalse(legs.keycodeIsTwin(at: 100))
        let ticket = legs.specialKeyDowns
        XCTAssertTrue(legs.keycodeShouldAct(ticket: ticket))
    }

    func testKeycodeLegAfterSpecialKeyIsSilentTwin() {
        var legs = BrightnessKeyLegPairing()
        legs.noteSpecialKeyDown(at: 100)
        XCTAssertTrue(legs.keycodeIsTwin(at: 100.01))
        XCTAssertTrue(legs.keycodeIsTwin(at: 100 + BrightnessKeyLegPairing.twinWindow))
        XCTAssertFalse(legs.keycodeIsTwin(at: 100.6))
    }

    func testKeycodeLegStandsDownWhenSpecialKeyTwinFollows() {
        var legs = BrightnessKeyLegPairing()
        let ticket = legs.specialKeyDowns
        legs.noteSpecialKeyDown(at: 100.02)
        XCTAssertFalse(legs.keycodeShouldAct(ticket: ticket))
    }

    func testDualLegHeldKeyAdjustsOncePerRepeat() {
        // Both legs repeat while held: the special key acts, every keycode leg is a twin.
        var legs = BrightnessKeyLegPairing()
        var adjustments = 0
        var time: TimeInterval = 100
        for _ in 0..<10 {
            legs.noteSpecialKeyDown(at: time)
            adjustments += 1
            if !legs.keycodeIsTwin(at: time + 0.005) { adjustments += 1 }
            time += 0.033
        }
        XCTAssertEqual(adjustments, 10)
    }

    private func disposition(
        _ key: MediaKeyKind, modifiers: MediaKeyModifiers = [], enabled: Bool = true,
        source: OSDControlSource = .builtin, volume: Bool = true,
        brightness: Bool = true, backlight: Bool = true
    ) -> MediaKeyDisposition {
        MediaKeyPolicy.disposition(
            for: key, modifiers: modifiers, replacementEnabled: enabled,
            selectedSource: source, volumeSupported: volume,
            brightnessSupported: brightness, backlightSupported: backlight)
    }
}
