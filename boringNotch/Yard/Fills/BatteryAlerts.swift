//
//  BatteryAlerts.swift
//  Notchyard
//
//  "Fully charged" and "low battery" notices, and the battery colour that warms as the
//  charge falls.
//

import Defaults
import SwiftUI

extension Defaults.Keys {
    /// Show a notice when the battery is full while plugged in.
    static let batteryFullAlert = Key<Bool>("batteryFullAlert", default: false)
    /// Show a notice when the battery falls to `batteryLowThreshold` on battery power.
    static let batteryLowAlert = Key<Bool>("batteryLowAlert", default: false)
    /// Charge (percent) at which the low-battery notice shows and the battery turns red.
    static let batteryLowThreshold = Key<Int>("batteryLowThreshold", default: 20)
    /// Colour the battery yellow, then red, as the charge falls (instead of only red at 20%).
    static let batteryGradedColors = Key<Bool>("batteryGradedColors", default: false)
}

/// Decides when the full and low notices show, once per crossing.
struct BatteryAlertTracker: Equatable {
    enum Alert: Equatable {
        case fullyCharged
        case low
    }

    static let thresholdRange = 5...50
    /// Level the charge has to fall below before "fully charged" can show again.
    static let fullRearmLevel = 95

    private(set) var fullArmed: Bool
    private(set) var lowArmed: Bool

    /// Starts disarmed for a condition that already holds, so launching the app at 100% or
    /// at a low charge shows nothing.
    init(level: Float, isPluggedIn: Bool, lowThreshold: Int) {
        let percent = Self.percent(level)
        fullArmed = !(isPluggedIn && percent >= 100)
        lowArmed = !(!isPluggedIn && percent <= Self.clamped(lowThreshold))
    }

    mutating func update(
        level: Float, isPluggedIn: Bool, lowThreshold: Int, fullEnabled: Bool, lowEnabled: Bool
    ) -> Alert? {
        let percent = Self.percent(level)
        let threshold = Self.clamped(lowThreshold)
        if percent < Self.fullRearmLevel { fullArmed = true }
        if percent > threshold { lowArmed = true }

        if isPluggedIn, percent >= 100, fullArmed {
            fullArmed = false
            return fullEnabled ? .fullyCharged : nil
        }
        if !isPluggedIn, percent <= threshold, lowArmed {
            lowArmed = false
            return lowEnabled ? .low : nil
        }
        return nil
    }

    static func clamped(_ threshold: Int) -> Int {
        min(thresholdRange.upperBound, max(thresholdRange.lowerBound, threshold))
    }

    private static func percent(_ level: Float) -> Int {
        level.isFinite ? Int(level.rounded()) : 0
    }
}

/// The battery fill colour.
enum BatteryTint: Equatable {
    case white, green, yellow, red

    /// - Parameter graded: yellow from ten points above the low threshold, red at it.
    ///   Off: red at 20% or below, as before.
    static func of(
        level: Float, isCharging: Bool, isPluggedIn: Bool, isInLowPowerMode: Bool,
        graded: Bool, lowThreshold: Int
    ) -> BatteryTint {
        if isInLowPowerMode { return .yellow }
        let onBattery = !isCharging && !isPluggedIn
        if onBattery {
            let red = graded ? Float(BatteryAlertTracker.clamped(lowThreshold)) : 20
            if level <= red { return .red }
            if graded, level <= red + 10 { return .yellow }
        }
        if isCharging || isPluggedIn || level == 100 { return .green }
        return .white
    }

    var color: Color {
        switch self {
        case .white: .white
        case .green: .green
        case .yellow: .yellow
        case .red: .red
        }
    }
}
