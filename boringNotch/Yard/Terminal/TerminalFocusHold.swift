//
//  TerminalFocusHold.swift
//  Notchyard
//
//  While the terminal has keyboard focus the notch stays open, even when the pointer leaves it,
//  the same way a Messages reply being typed holds it. Releasing focus (Escape at the prompt, a
//  click outside, switching away) lets the notch close normally.
//

import Foundation

/// Turns focus changes into one balanced hold on the notch: `begin` once when focus arrives,
/// `end` once when it goes, however often either is reported.
@MainActor
final class TerminalFocusHold {
    private let begin: () -> Void
    private let end: () -> Void
    private(set) var isHolding = false

    init(
        begin: @escaping () -> Void = { SharingStateManager.shared.beginInteraction() },
        end: @escaping () -> Void = { SharingStateManager.shared.endInteraction() }
    ) {
        self.begin = begin
        self.end = end
    }

    func update(focused: Bool) {
        guard focused != isHolding else { return }
        isHolding = focused
        focused ? begin() : end()
    }
}

enum TerminalEscapeRule {
    /// Escape releases the terminal's focus at the shell prompt. A full-screen program (vim, less,
    /// top: the alternate screen) gets it as a key, and Option-Escape or Control-[ always send it.
    static func releasesFocus(alternateScreen: Bool, modifiers: TerminalKeyModifiers) -> Bool {
        !alternateScreen && modifiers.isEmpty
    }
}
