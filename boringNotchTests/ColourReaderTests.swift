//
//  ColourReaderTests.swift
//  boringNotchTests
//
//  The colour reader's measuring logic with made-up and recorded light sensor values:
//  red, yellow, pale and dark things, a bright room, movement, a flickering lamp and a
//  missing sensor, plus white calibration, noticing something held to the screen, and the
//  limit of three light changes a second.
//

import XCTest

@testable import boringNotch

final class ColourReaderTests: XCTestCase {
    private let white = ColourReaderMath.defaultWhite
    /// The room light this Mac16,7's sensor read in a lit office (read-only probe).
    private let recordedOfficeRoom = ColourXYZ(x: 232.49, y: 233.25, z: 208.89)
    private let dimRoom = ColourXYZ(x: 2.1, y: 2.3, z: 1.6)

    // MARK: - Helpers

    private func colour(_ hex: Int) -> SampledColor {
        SampledColor(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255,
            alpha: 1
        )
    }

    /// A scan of `colour`: ten readings per step with a little alternating noise, the room
    /// leaking in throughout, and the second white scaled by `secondWhiteScale` (movement).
    private func scan(
        of colour: SampledColor,
        white: ColourXYZ? = nil,
        room: ColourXYZ,
        noise: Double = 0.005,
        secondWhiteScale: Double = 1,
        blackFlicker: Double = 0
    ) -> ColourScanSamples {
        let bounced = ColourReaderMath.bounced(for: colour, white: white ?? self.white)
        func jitter(_ value: ColourXYZ, _ index: Int) -> ColourXYZ {
            value * (1 + (index.isMultiple(of: 2) ? noise : -noise))
        }
        var samples = ColourScanSamples()
        for index in 0..<10 {
            samples.firstWhite.append(jitter(room + bounced, index))
            samples.black.append(jitter(room, index) * (1 + (index.isMultiple(of: 2) ? blackFlicker : -blackFlicker)))
            samples.secondWhite.append(jitter(room + bounced * secondWhiteScale, index))
        }
        return samples
    }

    private func read(_ samples: ColourScanSamples, white: ColourXYZ? = nil, brightness: Double? = 0.7) -> ColourScanVerdict {
        ColourScanEvaluator.evaluate(samples, white: white ?? self.white, brightness: brightness)
    }

    private func readColour(_ samples: ColourScanSamples, white: ColourXYZ? = nil, file: StaticString = #filePath, line: UInt = #line) -> SampledColor? {
        guard case .reading(let reading) = read(samples, white: white) else {
            XCTFail("expected a colour, got \(read(samples, white: white))", file: file, line: line)
            return nil
        }
        return ColourReaderMath.srgb(bounced: reading.bounced, white: white ?? self.white).colour
    }

    private func assertClose(_ actual: SampledColor?, _ expected: SampledColor, tolerance: Double = 3.0 / 255, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual else { return }
        XCTAssertEqual(actual.red, expected.red, accuracy: tolerance, "red of \(actual.hex) vs \(expected.hex)", file: file, line: line)
        XCTAssertEqual(actual.green, expected.green, accuracy: tolerance, "green of \(actual.hex) vs \(expected.hex)", file: file, line: line)
        XCTAssertEqual(actual.blue, expected.blue, accuracy: tolerance, "blue of \(actual.hex) vs \(expected.hex)", file: file, line: line)
    }

    // MARK: - Colours

    /// The red Santa hat nocamera's README reads as #D42E3F.
    func testRedInADimRoom() {
        let red = colour(0xD42E3F)
        assertClose(readColour(scan(of: red, room: dimRoom)), red)
    }

    func testYellowInADimRoom() {
        let yellow = colour(0xF2C230)
        assertClose(readColour(scan(of: yellow, room: dimRoom)), yellow)
    }

    func testPaleColourKeepsItsTint() {
        let pale = colour(0xF1E6D2)
        let read = readColour(scan(of: pale, room: dimRoom))
        assertClose(read, pale)
        XCTAssertNotEqual(read?.hex, "#FFFFFF")
    }

    /// Held closer than the white paper was, a pale colour reads brighter than white: it is
    /// scaled down to white's brightness and keeps its hue rather than clipping to white.
    func testBrighterThanWhiteIsScaledDownNotClipped() {
        let pale = colour(0xF1E6D2)
        let bounced = ColourReaderMath.bounced(for: pale, white: white) * 1.3
        let result = ColourReaderMath.srgb(bounced: bounced, white: white)
        XCTAssertTrue(result.brighterThanWhite)
        XCTAssertGreaterThan(result.colour.red, result.colour.blue + 0.05, "still warm")
    }

    func testDarkThingAsksToTryAgainInsteadOfGuessing() {
        let navy = colour(0x1E2238)
        XCTAssertEqual(read(scan(of: navy, room: dimRoom)), .problem(.nothingCameBack))
    }

    func testDarkReadingAtLowBrightnessAsksForBrightness() {
        let red = colour(0xD42E3F)
        let weak = ColourReaderMath.bounced(for: red, white: white) * 0.1
        var samples = ColourScanSamples()
        for _ in 0..<6 {
            samples.firstWhite.append(dimRoom + weak)
            samples.black.append(dimRoom)
            samples.secondWhite.append(dimRoom + weak)
        }
        XCTAssertEqual(read(samples, brightness: 0.3), .problem(.screenTooDim))
        XCTAssertEqual(read(samples, brightness: 0.8), .problem(.nothingCameBack))
    }

    /// Pressed flat in a lit office, the object blocks most of the room light; what leaks in
    /// is the same in all three steps and cancels out.
    func testBrightRoomPressedFlatStillReads() {
        let red = colour(0xD42E3F)
        assertClose(readColour(scan(of: red, room: recordedOfficeRoom * 0.2)), red)
    }

    /// Held loosely in a lit office, the room light swamps the screen's bounce.
    func testBrightRoomHeldLooselyAsksToTryAgain() {
        let grey = colour(0x555555)
        XCTAssertEqual(read(scan(of: grey, room: recordedOfficeRoom)), .problem(.roomTooBright))
    }

    func testMovementBetweenTheWhitesAsksToTryAgain() {
        let yellow = colour(0xF2C230)
        XCTAssertEqual(read(scan(of: yellow, room: dimRoom, secondWhiteScale: 1.5)), .problem(.moved))
        XCTAssertEqual(read(scan(of: yellow, room: dimRoom, secondWhiteScale: 0.6)), .problem(.moved))
    }

    func testMovementWithinAWhiteStepAsksToTryAgain() {
        let yellow = colour(0xF2C230)
        XCTAssertEqual(read(scan(of: yellow, room: dimRoom, noise: 0.2)), .problem(.moved))
    }

    func testFlickeringRoomLightAsksToTryAgain() {
        let red = colour(0xD42E3F)
        XCTAssertEqual(read(scan(of: red, room: recordedOfficeRoom * 0.5, noise: 0, blackFlicker: 0.2)), .problem(.unsteadyLight))
    }

    func testTooFewReadingsAsksToTryAgain() {
        var samples = scan(of: colour(0xD42E3F), room: dimRoom)
        samples.black = Array(samples.black.prefix(2))
        XCTAssertEqual(read(samples), .problem(.sensorSilent))
        XCTAssertEqual(read(ColourScanSamples()), .problem(.sensorSilent))
    }

    // MARK: - Missing sensor

    func testSensorThatStopsAnsweringIsReportedLost() {
        var health = ColourSensorHealth()
        XCTAssertNil(health.note(ColourXYZ(x: 10, y: 10, z: 10), at: 0, litAt: 0, brightness: 0.7))
        XCTAssertNil(health.note(nil, at: 1, litAt: 0, brightness: 0.7))
        XCTAssertNil(health.note(nil, at: 2.5, litAt: 0, brightness: 0.7))
        XCTAssertEqual(health.note(nil, at: 3.2, litAt: 0, brightness: 0.7), .sensorLost)
        XCTAssertNil(health.note(ColourXYZ(x: 10, y: 10, z: 10), at: 3.3, litAt: 0, brightness: 0.7), "answers again")
    }

    func testSensorWithoutColourIsReportedOnceThePageIsLit() {
        var health = ColourSensorHealth()
        XCTAssertNil(health.note(.zero, at: 1, litAt: nil, brightness: 0.7), "the page is dark")
        XCTAssertNil(health.note(.zero, at: 3, litAt: 1, brightness: 0.7))
        XCTAssertEqual(health.note(.zero, at: 5.5, litAt: 1, brightness: 0.7), .noColourChannels)
    }

    func testDimScreenWaitsBeforeCallingTheSensorColourless() {
        var health = ColourSensorHealth()
        XCTAssertNil(health.note(.zero, at: 10, litAt: 1, brightness: 0.2))
        var seen = ColourSensorHealth()
        _ = seen.note(ColourXYZ(x: 0, y: 1, z: 0), at: 0, litAt: 0, brightness: 0.7)
        XCTAssertNil(seen.note(.zero, at: 10, litAt: 0, brightness: 0.7), "it has reported colour before")
    }

    // MARK: - White calibration

    func testWhitePaperOnAnotherMacBecomesItsReference() {
        // A sensor that reads white paper dimmer and a little cooler than the M5 Max did.
        let thisMac = ColourXYZ(x: 301.2, y: 318.4, z: 352.0)
        let paper = scan(of: colour(0xFFFFFF), white: thisMac, room: dimRoom)
        guard case .success(let measured) = ColourScanEvaluator.calibration(paper, brightness: 0.7) else {
            return XCTFail("white paper should calibrate")
        }
        XCTAssertEqual(measured.y, thisMac.y, accuracy: thisMac.y * 0.01)

        let red = colour(0xD42E3F)
        assertClose(readColour(scan(of: red, white: thisMac, room: dimRoom), white: measured), red)
        let uncalibrated = readColour(scan(of: red, white: thisMac, room: dimRoom))
        XCTAssertNotEqual(uncalibrated?.hex, red.hex, "without calibration the other Mac reads off")
    }

    func testTintedPaperIsNotAcceptedAsWhite() {
        let samples = scan(of: colour(0xF2C230), room: dimRoom)
        XCTAssertEqual(ColourScanEvaluator.calibration(samples, brightness: 0.7), .failure(.notWhite))
    }

    func testCalibrationAsksAgainWhenItMoved() {
        let samples = scan(of: colour(0xFFFFFF), room: dimRoom, secondWhiteScale: 1.6)
        XCTAssertEqual(ColourScanEvaluator.calibration(samples, brightness: 0.7), .failure(.moved))
    }

    // MARK: - Noticing something held to the screen

    /// Feeds `value(t)` at 60 readings a second until something is found, as the reader stops
    /// watching then; returns that time and lock, if any.
    private func run(_ detector: inout ColourPresenceDetector, from start: Double, to end: Double, _ value: (Double) -> Double) -> [(Double, ColourPresenceDetector.Lock)] {
        var time = start
        while time < end {
            if let lock = detector.watch(value(time), at: time) { return [(time, lock)] }
            time += 1.0 / 60
        }
        return []
    }

    func testDimRoomNoticesSomethingHeldAndWaitsForItToBeTakenAway() {
        var detector = ColourPresenceDetector()
        // Room alone, then something held from t = 2 (its bounce lifts the reading).
        let held = run(&detector, from: 0, to: 3) { $0 < 2 ? 3 : 45 }
        XCTAssertEqual(held.count, 1)
        XCTAssertEqual(held.first?.1, .rise)
        XCTAssertLessThan(held.first?.0 ?? 99, 2.8)

        // After the reading it waits while the object is still there...
        detector.disarm(at: 3)
        XCTAssertTrue(run(&detector, from: 3, to: 5) { _ in 45 }.isEmpty)
        // ...and is ready again once it has been taken away.
        XCTAssertTrue(run(&detector, from: 5, to: 6) { _ in 3 }.isEmpty)
        XCTAssertTrue(detector.armed)
        XCTAssertEqual(run(&detector, from: 6, to: 7) { _ in 45 }.count, 1)
    }

    func testLitRoomNoticesSomethingCoveringTheSensor() {
        var detector = ColourPresenceDetector()
        let locks = run(&detector, from: 0, to: 3) { $0 < 1.5 ? 233 : 60 }
        XCTAssertEqual(locks.map(\.1), [.cover])
    }

    func testSteadyBrightRoomWithNothingHeldNeverMeasures() {
        var detector = ColourPresenceDetector()
        let locks = run(&detector, from: 0, to: 10) { 233 * (1 + 0.03 * sin($0 * 7)) }
        XCTAssertTrue(locks.isEmpty)
    }

    func testMovingObjectIsNotMeasuredUntilItHoldsStill() {
        var detector = ColourPresenceDetector()
        _ = run(&detector, from: 0, to: 1) { _ in 3 }
        let wobbling = run(&detector, from: 1, to: 3) { 30 + 25 * sin($0 * 40) }
        XCTAssertTrue(wobbling.isEmpty)
        XCTAssertEqual(run(&detector, from: 3, to: 4) { _ in 40 }.count, 1)
    }

    func testTakingItAwayDuringTheHoldCancels() {
        var detector = ColourPresenceDetector()
        _ = run(&detector, from: 0, to: 1) { _ in 3 }
        XCTAssertFalse(detector.shouldCancelHold(.rise, y: 45))
        XCTAssertTrue(detector.shouldCancelHold(.rise, y: 4))
    }

    // MARK: - Light changes

    func testLimiterAllowsThreeChangesInAnySecond() {
        var limiter = LightChangeLimiter()
        limiter.record(at: 0)
        limiter.record(at: 0.3)
        XCTAssertTrue(limiter.canChange(at: 0.6))
        limiter.record(at: 0.6)
        XCTAssertFalse(limiter.canChange(at: 0.9))
        XCTAssertFalse(limiter.canChange(at: 1.0))
        XCTAssertTrue(limiter.canChange(at: 1.01))
    }

    /// The page lights, the scan runs white, black, white, and the colour replaces it: no
    /// one-second window may hold more than three of those changes, with either timeline.
    func testAFullScanNeverChangesTheLightMoreThanThreeTimesASecond() {
        for timeline in [ColourScanTimeline.standard, .reducedMotion] {
            var limiter = LightChangeLimiter()
            var changes: [Double] = []
            // The page lit up just before something was held there.
            limiter.record(at: 0)
            changes.append(0)
            var time = 0.3
            while !limiter.canChange(at: time) { time += 1.0 / 60 }
            limiter.record(at: time)
            changes.append(time)
            var sequencer = ColourScanSequencer(start: time, timeline: timeline, peak: 4)
            var lastStep = ColourScanStep.firstWhite
            var frame = sequencer.advance(to: time, limiter: &limiter)
            while frame.step != .done {
                time += 1.0 / 60
                frame = sequencer.advance(to: time, limiter: &limiter)
                if frame.step != lastStep {
                    changes.append(time)
                    lastStep = frame.step
                }
                XCTAssertLessThan(time, 10, "the scan finishes")
            }
            XCTAssertEqual(changes.count, 5)
            for start in changes {
                XCTAssertLessThanOrEqual(changes.filter { $0 >= start && $0 - start <= 1 }.count, 3, "\(timeline): \(changes)")
            }
        }
    }

    func testScanReadsOnlyAfterTheLightHasSettled() {
        for timeline in [ColourScanTimeline.standard, .reducedMotion] {
            XCTAssertGreaterThanOrEqual(timeline.steps[0] - timeline.tail, timeline.rise)
            XCTAssertGreaterThan(timeline.steps[1] - timeline.tail, timeline.ramp)
            XCTAssertGreaterThan(timeline.steps[2] - timeline.tail, timeline.ramp)
        }
        XCTAssertGreaterThan(ColourScanTimeline.reducedMotion.ramp, ColourScanTimeline.standard.ramp, "softer fades")
    }

    func testScanLightGoesWhiteBlackWhite() {
        var limiter = LightChangeLimiter()
        var sequencer = ColourScanSequencer(start: 0, timeline: .standard, peak: 4)
        XCTAssertEqual(sequencer.advance(to: 0, limiter: &limiter).lamp, 1, accuracy: 0.001, "starts at the page's white")
        XCTAssertEqual(sequencer.advance(to: 0.5, limiter: &limiter).lamp, 4, accuracy: 0.001)
        let black = sequencer.advance(to: 0.56, limiter: &limiter)
        XCTAssertEqual(black.step, .black)
        XCTAssertEqual(sequencer.advance(to: 0.9, limiter: &limiter).lamp, 0, accuracy: 0.001)
        XCTAssertTrue(sequencer.advance(to: 0.9, limiter: &limiter).sampling)
        XCTAssertEqual(sequencer.advance(to: 1.2, limiter: &limiter).step, .secondWhite)
        XCTAssertEqual(sequencer.advance(to: 1.4, limiter: &limiter).lamp, 4, accuracy: 0.001)
    }

    // MARK: - Formats

    func testOKLCH() {
        XCTAssertEqual(colour(0xFF0000).oklch, "oklch(62.8% 0.258 29.2)")
        XCTAssertEqual(colour(0xFFFFFF).oklch, "oklch(100.0% 0.000 0.0)")
        XCTAssertEqual(colour(0x000000).oklch, "oklch(0.0% 0.000 0.0)")
        XCTAssertEqual(colour(0xD42E3F).string(for: .oklch), "oklch(57.1% 0.200 21.5)")
    }

    func testTextColourReadsOnTheColour() {
        XCTAssertTrue(ColourReaderMath.prefersDarkText(on: colour(0xF2C230)))
        XCTAssertFalse(ColourReaderMath.prefersDarkText(on: colour(0x1E2238)))
    }

    // MARK: - Your colours

    @MainActor
    func testHistoryKeepsColoursAcrossLaunchesWithNamesAndDeletes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("colours-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = ColourHistoryStore(fileURL: url)
        let red = store.add(colour(0xD42E3F), source: .object, calibrated: false)
        let blue = store.add(colour(0x2255CC), source: .screen)
        store.rename(red.id, to: "  Santa hat ")
        store.saveNow()
        store.delete(blue.id)

        let reopened = ColourHistoryStore(fileURL: url)
        XCTAssertEqual(reopened.entries.map(\.id), [red.id])
        XCTAssertEqual(reopened.entries.first?.name, "Santa hat")
        XCTAssertEqual(reopened.entries.first?.colour.hex, "#D42E3F")
        XCTAssertEqual(reopened.entries.first?.source, .object)

        reopened.rename(red.id, to: "")
        reopened.saveNow()
        XCTAssertNil(ColourHistoryStore(fileURL: url).entries.first?.name)
    }

    func testCSVExportQuotesAndDefusesFormulas() {
        let date = Date(timeIntervalSince1970: 0)
        let entries = [
            ColourHistoryEntry(date: date, colour: colour(0xD42E3F), source: .object, calibrated: true, name: "Hat, red \"Santa\""),
            ColourHistoryEntry(date: date.addingTimeInterval(1), colour: colour(0x000000), source: .screen, name: "=HYPERLINK(\"x\")")
        ]
        let lines = ColourHistoryExport.csv(entries).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[0], "date,name,hex,rgb,oklch,source,calibrated")
        XCTAssertEqual(lines[1], "1970-01-01T00:00:00Z,\"Hat, red \"\"Santa\"\"\",#D42E3F,\"rgb(212, 46, 63)\",oklch(57.1% 0.200 21.5),object,yes")
        XCTAssertTrue(lines[2].hasPrefix("1970-01-01T00:00:01Z,\"'=HYPERLINK(\"\"x\"\")\",#000000"))
    }

    func testJSONExportHasEveryFormat() throws {
        let entry = ColourHistoryEntry(date: Date(timeIntervalSince1970: 0), colour: colour(0xF2C230), source: .object, calibrated: false)
        let rows = try JSONSerialization.jsonObject(with: ColourHistoryExport.json([entry])) as? [[String: Any]]
        XCTAssertEqual(rows?.first?["hex"] as? String, "#F2C230")
        XCTAssertEqual(rows?.first?["rgb"] as? String, "rgb(242, 194, 48)")
        XCTAssertNotNil(rows?.first?["oklch"] as? String)
        XCTAssertEqual(rows?.first?["calibrated"] as? Bool, false)
    }
}
