//
//  NotchHoverTiming.swift
//  Notchyard
//
//  How long the open notch waits after the pointer leaves before it closes.
//

import Defaults
import Foundation

extension Defaults.Keys {
    /// Seconds the open notch stays open after the pointer leaves it. 0.35 s is the delay
    /// the notch always used.
    static let notchCloseDelay = Key<TimeInterval>("notchCloseDelay", default: NotchHoverTiming.defaultCloseDelay)
}

enum NotchHoverTiming {
    static let defaultCloseDelay: TimeInterval = 0.35
    static let closeDelayRange: ClosedRange<TimeInterval> = 0...3

    /// The stored close delay, kept inside the range the setting offers, in milliseconds.
    static func closeDelayMilliseconds(_ seconds: TimeInterval) -> Double {
        guard seconds.isFinite else { return defaultCloseDelay * 1000 }
        return (min(closeDelayRange.upperBound, max(closeDelayRange.lowerBound, seconds)) * 1000).rounded()
    }

    static var closeDelayMilliseconds: Double {
        closeDelayMilliseconds(Defaults[.notchCloseDelay])
    }
}
