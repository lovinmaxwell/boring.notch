//
//  QuickControlsAndHUD.swift
//  Notchyard
//
//  Closed-notch quick controls on the music activity, and the icon-only inline HUD.
//

import Defaults
import Foundation

extension Defaults.Keys {
    /// On the closed notch: hovering the artwork shows the song, clicking the spectrum plays
    /// or pauses, and neither opens the notch. Off by default.
    static let closedNotchQuickControls = Key<Bool>("closedNotchQuickControls", default: false)
    /// The inline volume and brightness indicator shows only the icon, the bar and the value.
    static let inlineOSDIconOnly = Key<Bool>("inlineOSDIconOnly", default: false)
}

enum ClosedNotchQuickControls {
    /// Hover-opening waits while the pointer is on a quick control or the song peek it
    /// brought up is still showing.
    static func holdsHoverOpen(isOverControl: Bool, holdUntil: Date, now: Date) -> Bool {
        isOverControl || now < holdUntil
    }

    /// How long the song peek from the artwork holds hover-opening back.
    static func holdDuration(peekDuration: TimeInterval) -> TimeInterval {
        max(1.5, min(10, peekDuration.isFinite ? peekDuration : 1.5))
    }
}

enum InlineOSDStyle {
    /// The icon-only style always shows the value; otherwise the percentage setting decides.
    static func showsValue(iconOnly: Bool, showPercentage: Bool) -> Bool {
        iconOnly || showPercentage
    }
}
