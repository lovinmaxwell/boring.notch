//
//  NotchDisplaySelection.swift
//  Notchyard
//
//  Which displays get a notch when the display behaviour is "the displays I choose".
//

import AppKit
import Defaults

extension Defaults.Keys {
    /// Displays (by display UUID) that get a notch in the "displays I choose" mode.
    static let notchDisplayUUIDs = Key<Set<String>>("notchDisplayUUIDs", default: [])
}

enum NotchDisplaySelection {
    /// The connected displays that get a notch, in the order they are connected.
    ///
    /// In the chosen-displays mode, a choice that matches no connected display falls back
    /// to the main display, so unplugging the chosen ones never leaves the Mac without a notch.
    static func notchDisplayUUIDs(
        mode: DisplayMode, connected: [String], chosen: Set<String>, main: String?
    ) -> [String] {
        switch mode {
        case .allDisplays:
            return connected
        case .chosenDisplays:
            let picked = connected.filter(chosen.contains)
            if !picked.isEmpty { return picked }
            if let main, connected.contains(main) { return [main] }
            return Array(connected.prefix(1))
        case .preferredDisplay, .fallbackIfPreferredUnavailable, .activeDisplay:
            return []
        }
    }

    /// The screens that get their own notch window in a per-display mode.
    @MainActor
    static func notchScreens() -> [NSScreen] {
        let screens = NSScreen.screens
        let uuids = Set(notchDisplayUUIDs(
            mode: Defaults[.displayMode],
            connected: screens.compactMap(\.displayUUID),
            chosen: Defaults[.notchDisplayUUIDs],
            main: NSScreen.main?.displayUUID
        ))
        return screens.filter { $0.displayUUID.map(uuids.contains) ?? false }
    }

    /// Ticks or unticks one display, never leaving the choice empty.
    static func toggling(_ uuid: String, in chosen: Set<String>, connected: [String]) -> Set<String> {
        var next = chosen.intersection(connected)
        if next.contains(uuid) {
            guard next.count > 1 else { return chosen }
            next.remove(uuid)
        } else {
            next.insert(uuid)
        }
        // Keep choices for displays that are not connected right now.
        return next.union(chosen.subtracting(connected))
    }
}
