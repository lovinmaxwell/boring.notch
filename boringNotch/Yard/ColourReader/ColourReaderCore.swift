//
//  ColourReaderCore.swift
//  Notchyard
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  The colour reader's measuring logic, kept free of AppKit and hardware so it can be
//  tested with recorded or made-up sensor values.
//
//  The method and its constants are adapted from nocamera by Cody Collier
//  (https://github.com/os6/nocamera, commit 8ba735699183468fe8ce8e969a29dd7aa392cb52),
//  MIT licence; see THIRD_PARTY_LICENSES. The screen lights the object with white, goes
//  black so the light sensor can measure the room alone, and lights it again. White minus
//  black is the screen's light bounced back off the object, divided by what plain white
//  paper bounces back the same way.
//

import Foundation

/// A light sensor reading as CIE X, Y and Z, in the sensor's own units.
struct ColourXYZ: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var z: Double

    static let zero = ColourXYZ(x: 0, y: 0, z: 0)

    var sum: Double { x + y + z }

    static func + (lhs: ColourXYZ, rhs: ColourXYZ) -> ColourXYZ {
        ColourXYZ(x: lhs.x + rhs.x, y: lhs.y + rhs.y, z: lhs.z + rhs.z)
    }

    static func - (lhs: ColourXYZ, rhs: ColourXYZ) -> ColourXYZ {
        ColourXYZ(x: lhs.x - rhs.x, y: lhs.y - rhs.y, z: lhs.z - rhs.z)
    }

    static func * (lhs: ColourXYZ, rhs: Double) -> ColourXYZ {
        ColourXYZ(x: lhs.x * rhs, y: lhs.y * rhs, z: lhs.z * rhs)
    }

    /// Each component at least zero.
    var clampedToPositive: ColourXYZ { ColourXYZ(x: max(0, x), y: max(0, y), z: max(0, z)) }

    static func mean(_ values: [ColourXYZ]) -> ColourXYZ {
        guard !values.isEmpty else { return .zero }
        return values.reduce(.zero, +) * (1 / Double(values.count))
    }
}

// MARK: - Colour conversion

enum ColourReaderMath {
    /// White paper as measured on the MacBook Pro (Mac17,10, M5 Max) nocamera was calibrated
    /// on. Other Macs differ, which is why the reader asks for its own white paper reading.
    static let defaultWhite = ColourXYZ(x: 641.7, y: 674.2, z: 712.8)

    static func linear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func gamma(_ v: Double) -> Double {
        let c = max(0, min(1, v))
        return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    /// The bounced light as an sRGB colour, with `white` (white paper's bounce) as the
    /// reference. A reading brighter than white (something held closer than the paper was)
    /// is scaled down to white's brightness. Returns whether that happened too.
    static func srgb(bounced: ColourXYZ, white: ColourXYZ) -> (colour: SampledColor, brighterThanWhite: Bool) {
        var x = bounced.x / max(white.x, 1e-9) * 0.9505
        var y = bounced.y / max(white.y, 1e-9)
        var z = bounced.z / max(white.z, 1e-9) * 1.089
        let top = max(x / 0.9505, y, z / 1.089)
        if top > 1 {
            x /= top
            y /= top
            z /= top
        }
        let colour = SampledColor(
            red: gamma(3.2406 * x - 1.5372 * y - 0.4986 * z),
            green: gamma(-0.9689 * x + 1.8758 * y + 0.0415 * z),
            blue: gamma(0.0557 * x - 0.2040 * y + 1.0570 * z),
            alpha: 1
        )
        return (colour, top > 1)
    }

    /// The sensor reading an sRGB colour would give under the same light, the inverse of
    /// `srgb(bounced:white:)` for colours inside sRGB. Used by the tests to make up readings.
    static func bounced(for colour: SampledColor, white: ColourXYZ) -> ColourXYZ {
        let (r, g, b) = (linear(colour.red), linear(colour.green), linear(colour.blue))
        let x = 0.4124 * r + 0.3576 * g + 0.1805 * b
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let z = 0.0193 * r + 0.1192 * g + 0.9505 * b
        return ColourXYZ(x: x / 0.9505 * white.x, y: y * white.y, z: z / 1.089 * white.z)
    }

    /// OKLab lightness, a and b of an sRGB colour.
    static func oklab(_ colour: SampledColor) -> (l: Double, a: Double, b: Double) {
        let r = linear(min(1, max(0, colour.red)))
        let g = linear(min(1, max(0, colour.green)))
        let b = linear(min(1, max(0, colour.blue)))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    /// WCAG relative luminance.
    static func luminance(_ colour: SampledColor) -> Double {
        0.2126 * linear(min(1, max(0, colour.red)))
            + 0.7152 * linear(min(1, max(0, colour.green)))
            + 0.0722 * linear(min(1, max(0, colour.blue)))
    }

    /// Whether near-black text reads better on `colour` than white text does.
    static func prefersDarkText(on colour: SampledColor) -> Bool {
        let l = luminance(colour)
        return (l + 0.05) / 0.05 >= 1.05 / (l + 0.05)
    }
}

extension SampledColor {
    /// CSS `oklch()` with lightness as a percentage; an achromatic colour gets hue 0.
    var oklch: String {
        let lab = ColourReaderMath.oklab(self)
        let chroma = hypot(lab.a, lab.b)
        var hue = atan2(lab.b, lab.a) * 180 / .pi
        if hue < 0 { hue += 360 }
        if chroma < 0.0005 { hue = 0 }
        return String(format: "oklch(%.1f%% %.3f %.1f)", lab.l * 100, chroma, hue)
    }
}

/// Why the colour reader cannot run on this Mac right now.
enum ColourReaderUnavailable: Error, Equatable, Sendable {
    /// No built-in display, or the lid is closed.
    case noBuiltInDisplay
    /// The private calls are missing from this macOS.
    case noSensorAccess
    /// No ambient light sensor was found.
    case noLightSensor
    /// The sensor only reports brightness, not colour (a Mac without True Tone).
    case noColourChannels
    /// The sensor stopped answering during a session.
    case sensorLost
}

// MARK: - Judging a scan

/// Why a scan gives no colour. Each one asks the user to try again in its own words.
enum ColourReadProblem: Error, Equatable, Sendable {
    /// The sensor gave too few readings during a step.
    case sensorSilent
    /// Almost no light came back: something very dark, or nothing held close.
    case nothingCameBack
    /// The brightness is too low for the screen to light the object.
    case screenTooDim
    /// The two white readings disagree: the object or the Mac moved.
    case moved
    /// Room light leaking around the object is much stronger than the screen's bounce.
    case roomTooBright
    /// The room's light changed while it was measured (a flickering or switched lamp).
    case unsteadyLight
    /// A white calibration reading that is clearly tinted.
    case notWhite
}

/// The sensor readings taken in the settled tail of each scan step.
struct ColourScanSamples: Equatable, Sendable {
    var firstWhite: [ColourXYZ] = []
    var black: [ColourXYZ] = []
    var secondWhite: [ColourXYZ] = []

    mutating func append(_ value: ColourXYZ, for step: ColourScanStep) {
        switch step {
        case .firstWhite: firstWhite.append(value)
        case .black: black.append(value)
        case .secondWhite: secondWhite.append(value)
        case .done: break
        }
    }
}

/// A scan that passed every check.
struct ColourScanReading: Equatable, Sendable {
    /// The screen's light bounced off the object (white minus black).
    let bounced: ColourXYZ
    /// The room's light alone, read while the screen was black.
    let room: ColourXYZ
}

enum ColourScanVerdict: Equatable, Sendable {
    case reading(ColourScanReading)
    case problem(ColourReadProblem)
}

enum ColourScanEvaluator {
    static let minimumSamples = 3
    /// Below this share of white paper's bounce, nothing useful came back.
    static let darkShare = 0.07
    /// A white calibration reading must reach this share of the default white.
    static let calibrationShare = 0.02
    /// The two white readings may differ by this share of the bounce.
    static let maximumDrift = 0.3
    /// Room light may be this many times the bounce.
    static let maximumRoomRatio = 3.0
    /// The black readings may spread by this share of the bounce.
    static let maximumBlackSpread = 0.25
    /// Brightness settings below this cannot light the object.
    static let minimumBrightness = 0.45
    /// A white reading's X/Y and Z/Y may differ this much from the default white's.
    static let whiteTolerance = 0.35

    static func evaluate(
        _ samples: ColourScanSamples,
        white: ColourXYZ,
        brightness: Double?,
        darkShare: Double = darkShare
    ) -> ColourScanVerdict {
        guard samples.firstWhite.count >= minimumSamples,
              samples.black.count >= minimumSamples,
              samples.secondWhite.count >= minimumSamples
        else { return .problem(.sensorSilent) }

        let first = ColourXYZ.mean(samples.firstWhite)
        let second = ColourXYZ.mean(samples.secondWhite)
        let black = ColourXYZ.mean(samples.black)
        let lit = (first + second) * 0.5
        let bounced = (lit - black).clampedToPositive

        if bounced.y < white.y * darkShare {
            if let brightness, brightness < minimumBrightness { return .problem(.screenTooDim) }
            return .problem(.nothingCameBack)
        }
        let whites = (samples.firstWhite + samples.secondWhite).map(\.y)
        let drift = abs(first.y - second.y) / bounced.y
        let withinWhite = max(spread(samples.firstWhite.map(\.y)), spread(samples.secondWhite.map(\.y))) / bounced.y
        if drift > maximumDrift || withinWhite > maximumDrift || whites.contains(where: { $0 < black.y }) {
            return .problem(.moved)
        }
        if black.y > bounced.y * maximumRoomRatio { return .problem(.roomTooBright) }
        if spread(samples.black.map(\.y)) > bounced.y * maximumBlackSpread { return .problem(.unsteadyLight) }
        return .reading(ColourScanReading(bounced: bounced, room: black))
    }

    /// A scan of white paper, checked and returned as the new reference white.
    static func calibration(
        _ samples: ColourScanSamples,
        brightness: Double?,
        reference: ColourXYZ = ColourReaderMath.defaultWhite
    ) -> Result<ColourXYZ, ColourReadProblem> {
        switch evaluate(samples, white: reference, brightness: brightness, darkShare: calibrationShare) {
        case .problem(let problem):
            return .failure(problem)
        case .reading(let reading):
            let white = reading.bounced
            let xRatio = (white.x / white.y) / (reference.x / reference.y)
            let zRatio = (white.z / white.y) / (reference.z / reference.y)
            guard abs(xRatio - 1) <= whiteTolerance, abs(zRatio - 1) <= whiteTolerance else {
                return .failure(.notWhite)
            }
            return .success(white)
        }
    }

    private static func spread(_ values: [Double]) -> Double {
        guard let low = values.min(), let high = values.max() else { return 0 }
        return high - low
    }
}

// MARK: - Something held to the screen

/// Notices something held against the screen from the light sensor's Y alone.
///
/// `room` is what the sensor reads with nothing close. In a dim room the lit page bounces
/// off a held object and the reading rises well above the room; in a lit room a held
/// object can also cover the sensor and the reading falls deep below it. Either, held
/// steady for a moment, counts. In a lit room the two can cancel out, so Space always
/// measures at once. Feed it about 60 readings a second.
struct ColourPresenceDetector: Sendable {
    enum Lock: Equatable, Sendable {
        /// The reading rose well above the room.
        case rise
        /// The reading fell well below a lit room.
        case cover
    }

    static let litRoom = 25.0
    static let steadyWindow: TimeInterval = 0.5
    static let presentFor: TimeInterval = 0.2
    static let awayFor: TimeInterval = 0.3
    /// Still disarmed and seeing "something" this long after a reading: the room changed.
    static let relearnAfter: TimeInterval = 8

    private(set) var room: Double?
    /// False after a reading until the object has been taken away.
    private(set) var armed = true
    private var recent: [(time: TimeInterval, y: Double)] = []
    private var presentSince: TimeInterval?
    private var awaySince: TimeInterval?
    private var disarmedAt: TimeInterval?
    private var cooldownUntil: TimeInterval = 0

    var isLitRoom: Bool { (room ?? 0) >= Self.litRoom }

    static func presentLine(_ room: Double) -> Double { max(room * 1.8, room + 10) }
    static func awayLine(_ room: Double) -> Double { max(room * 1.35, room + 5) }
    func coverLine(_ room: Double) -> Double { isLitRoom ? room * 0.45 : -1 }

    /// Forget the room and learn it again after `cooldown` (the page changed, the Mac woke).
    mutating func relearn(at time: TimeInterval, cooldown: TimeInterval) {
        room = nil
        recent = []
        presentSince = nil
        awaySince = nil
        cooldownUntil = time + cooldown
    }

    /// After a reading: wait until the object is taken away before measuring again.
    mutating func disarm(at time: TimeInterval) {
        armed = false
        disarmedAt = time
        presentSince = nil
        awaySince = nil
        recent = []
    }

    /// Feeds one reading; returns how something was found once it has been held close and
    /// steady long enough.
    mutating func watch(_ y: Double, at time: TimeInterval) -> Lock? {
        guard time >= cooldownUntil else { return nil }
        guard var room else {
            self.room = y
            recent = [(time, y)]
            return nil
        }
        recent.append((time, y))
        recent.removeAll { time - $0.time > Self.steadyWindow }

        let low = y < coverLine(room)
        let present = y > Self.presentLine(room) || low
        let away = y < Self.awayLine(room) && !low
        // The room level follows the light while nothing is close: quickly when it gets
        // darker in a dim room (or the page under it darkens), slowly otherwise.
        if y < room && !low && !isLitRoom {
            room += 0.15 * (y - room)
        } else if away {
            room += 0.02 * (y - room)
        } else if !present {
            room += 0.002 * (y - room)
        }
        self.room = room

        let values = recent.map(\.y)
        let highest = values.max() ?? y
        let lowest = values.min() ?? y
        let span = time - (recent.first?.time ?? time)
        let steady = span >= Self.steadyWindow * 0.66 && highest - lowest < max(0.25 * highest, 1.5)

        awaySince = away ? (awaySince ?? time) : nil
        guard armed else {
            presentSince = nil
            if let awaySince, time - awaySince >= Self.awayFor {
                armed = true
                disarmedAt = nil
            } else if present, steady, let disarmedAt, time - disarmedAt >= Self.relearnAfter {
                self.room = y
                armed = true
                self.disarmedAt = nil
            }
            return nil
        }
        presentSince = present && steady ? (presentSince ?? time) : nil
        guard let since = presentSince, time - since >= Self.presentFor else { return nil }
        presentSince = nil
        return y > Self.presentLine(room) ? .rise : .cover
    }

    /// Whether the object was taken away again while the scan was about to start.
    func shouldCancelHold(_ lock: Lock, y: Double) -> Bool {
        guard let room else { return false }
        switch lock {
        case .rise: return y < room + 0.8 * (Self.presentLine(room) - room)
        case .cover: return y > room * 0.8
        }
    }
}

// MARK: - The sensor's health

/// Watches the readings for a sensor that stopped answering, or one that never reports
/// colour (a Mac without True Tone reads brightness only).
struct ColourSensorHealth: Sendable {
    /// Unanswered this long, the sensor is gone.
    static let lostAfter: TimeInterval = 2
    /// No colour this long on a lit page, it can't see colour.
    static let colourlessAfter: TimeInterval = 4

    private(set) var sawColour = false
    private var missingSince: TimeInterval?

    /// `litAt` is when the page lit up (nil while it is dark); `brightness` the setting, when
    /// known. A dim screen may simply be too dark to give a colour reading, so it waits.
    mutating func note(_ reading: ColourXYZ?, at time: TimeInterval, litAt: TimeInterval?, brightness: Double?) -> ColourReaderUnavailable? {
        guard let reading else {
            let since = missingSince ?? time
            missingSince = since
            return time - since > Self.lostAfter ? .sensorLost : nil
        }
        missingSince = nil
        if reading.sum > 0 { sawColour = true }
        if !sawColour, let litAt, time - litAt > Self.colourlessAfter,
           (brightness ?? 1) >= ColourScanEvaluator.minimumBrightness {
            return .noColourChannels
        }
        return nil
    }
}

// MARK: - Light changes

/// Never more than three changes of the screen's light in any one second.
struct LightChangeLimiter: Sendable {
    static let maximumPerSecond = 3

    private(set) var changes: [TimeInterval] = []

    func canChange(at time: TimeInterval) -> Bool {
        changes.filter { time - $0 <= 1 }.count < Self.maximumPerSecond
    }

    mutating func record(at time: TimeInterval) {
        changes.append(time)
        changes.removeAll { time - $0 > 1 }
    }
}

// MARK: - The scan

enum ColourScanStep: Int, Equatable, Sendable {
    case firstWhite
    case black
    case secondWhite
    case done
}

/// How long each step lasts and how the light moves between them.
struct ColourScanTimeline: Equatable, Sendable {
    /// First white, black, second white.
    var steps: [TimeInterval]
    /// White to black and back.
    var ramp: TimeInterval
    /// From the lit page up to the screen's brightest white.
    var rise: TimeInterval
    /// The last part of each step is read.
    var tail: TimeInterval
    /// How long the colour takes to fill the screen.
    var pour: TimeInterval

    static let standard = ColourScanTimeline(steps: [0.55, 0.45, 0.45], ramp: 0.12, rise: 0.3, tail: 0.2, pour: 1.25)
    /// Reduce Motion: softer, slower fades, with the reading window still after them.
    static let reducedMotion = ColourScanTimeline(steps: [0.75, 0.6, 0.6], ramp: 0.3, rise: 0.5, tail: 0.2, pour: 0.8)
}

/// Drives the screen through white, black and white again, asking the limiter before each
/// change of light. `lamp` is in screen units: 0 black, 1 the page's white, `peak` the
/// brightest white the screen can give.
struct ColourScanSequencer: Sendable {
    let timeline: ColourScanTimeline
    let peak: Double
    private(set) var step: ColourScanStep = .firstWhite
    private(set) var stepStart: TimeInterval

    /// Starts the scan; the caller records the first change of light.
    init(start: TimeInterval, timeline: ColourScanTimeline, peak: Double) {
        self.timeline = timeline
        self.peak = peak
        stepStart = start
    }

    struct Frame: Equatable, Sendable {
        let step: ColourScanStep
        let lamp: Double
        /// Whether the reading now belongs to the step's sample.
        let sampling: Bool
        /// 0 to 1 through the whole scan.
        let progress: Double
    }

    mutating func advance(to time: TimeInterval, limiter: inout LightChangeLimiter) -> Frame {
        if step != .done, time - stepStart >= timeline.steps[step.rawValue], limiter.canChange(at: time) {
            // The end of the last step is a change too: the colour or the page replaces it.
            limiter.record(at: time)
            step = ColourScanStep(rawValue: step.rawValue + 1) ?? .done
            stepStart = time
        }
        let elapsed = time - stepStart
        let total = timeline.steps.reduce(0, +)
        let before = timeline.steps.prefix(step.rawValue).reduce(0, +)
        let progress = step == .done ? 1 : min(1, (before + min(elapsed, timeline.steps[step.rawValue])) / total)
        switch step {
        case .firstWhite:
            let lamp = 1 + (peak - 1) * Self.ease(elapsed / timeline.rise)
            return Frame(step: step, lamp: lamp, sampling: isSampling(elapsed), progress: progress)
        case .black:
            return Frame(step: step, lamp: peak * (1 - Self.ease(elapsed / timeline.ramp)), sampling: isSampling(elapsed), progress: progress)
        case .secondWhite:
            return Frame(step: step, lamp: peak * Self.ease(elapsed / timeline.ramp), sampling: isSampling(elapsed), progress: progress)
        case .done:
            return Frame(step: .done, lamp: 1, sampling: false, progress: 1)
        }
    }

    /// The tail of the step, and on past its end while the limiter holds the light.
    private func isSampling(_ elapsed: TimeInterval) -> Bool {
        elapsed >= timeline.steps[step.rawValue] - timeline.tail
    }

    static func ease(_ x: Double) -> Double {
        let c = max(0, min(1, x))
        return c * c * (3 - 2 * c)
    }
}
