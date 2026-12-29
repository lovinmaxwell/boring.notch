//
//  NotchWidgetKind.swift
//  Notchyard
//
//  The small widgets the Widgets workspace can hold, and the pure layout edits
//  (add, remove, reorder) behind its edit mode.
//

import Defaults
import Foundation

enum NotchWidgetKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case nowPlaying
    case clock
    case nextEvent
    case weather
    case todos
    case timer
    case stats
    case clipboard
    case shelf
    case battery
    case scripts
    case cueReader
    case shortcuts
    case appVolume

    var id: String { rawValue }

    static let defaultLayout: [NotchWidgetKind] = [.nowPlaying, .clock, .nextEvent, .shelf]

    /// Most widgets the grid holds.
    static let maximumCount = 12

    var title: String {
        switch self {
        case .nowPlaying: String(localized: "Now Playing", comment: "Widget name")
        case .clock: String(localized: "Clock", comment: "Widget name")
        case .nextEvent: String(localized: "Next Event", comment: "Widget name")
        case .weather: String(localized: "Weather", comment: "Widget name")
        case .todos: String(localized: "Todos", comment: "Widget name")
        case .timer: String(localized: "Focus Timer", comment: "Widget name")
        case .stats: String(localized: "CPU & Memory", comment: "Widget name")
        case .clipboard: String(localized: "Last Copied", comment: "Widget name")
        case .shelf: String(localized: "Shelf", comment: "Widget name")
        case .battery: String(localized: "Battery", comment: "Widget name")
        case .scripts: String(localized: "Scripts", comment: "Widget name")
        case .cueReader: String(localized: "Cue Reader", comment: "Widget name")
        case .shortcuts: String(localized: "Shortcuts", comment: "Widget name")
        case .appVolume: String(localized: "App Volume", comment: "Widget name")
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: "music.note"
        case .clock: "clock"
        case .nextEvent: "calendar"
        case .weather: "cloud.sun"
        case .todos: "checklist"
        case .timer: "timer"
        case .stats: "cpu"
        case .clipboard: "doc.on.clipboard"
        case .shelf: "tray"
        case .battery: "battery.75percent"
        case .scripts: "chevron.left.forwardslash.chevron.right"
        case .cueReader: "text.alignleft"
        case .shortcuts: "bolt.circle"
        case .appVolume: "slider.horizontal.3"
        }
    }

    /// The feature setting a widget reads from, when it has one. A widget whose feature is
    /// off still shows, with a hint to turn the feature on.
    var requiredFeature: Defaults.Key<Bool>? {
        switch self {
        case .nextEvent: .showCalendar
        case .weather: .showWeather
        case .todos: .showTodosTab
        case .timer: .enablePomodoro
        case .stats: .systemStatsEnabled
        case .clipboard: .clipboardHistoryEnabled
        case .shelf: .boringShelf
        case .scripts: .scriptsEnabled
        case .cueReader: .cueReaderEnabled
        case .shortcuts: .showShortcutsTab
        case .appVolume: .appVolumeMixerEnabled
        case .nowPlaying, .clock, .battery: nil
        }
    }

    var isFeatureEnabled: Bool { requiredFeature.map { Defaults[$0] } ?? true }
}

/// Layout edits on the stored widget list. Unknown or repeated entries (from a newer or
/// older build) are dropped when the list is read.
enum NotchWidgetLayout {
    static func resolve(_ stored: [String]) -> [NotchWidgetKind] {
        var seen = Set<NotchWidgetKind>()
        return stored.compactMap(NotchWidgetKind.init(rawValue:))
            .filter { seen.insert($0).inserted }
            .prefix(NotchWidgetKind.maximumCount)
            .map { $0 }
    }

    /// Widgets that can still be added.
    static func addable(to layout: [NotchWidgetKind]) -> [NotchWidgetKind] {
        guard layout.count < NotchWidgetKind.maximumCount else { return [] }
        return NotchWidgetKind.allCases.filter { !layout.contains($0) }
    }

    static func adding(_ kind: NotchWidgetKind, to layout: [NotchWidgetKind]) -> [NotchWidgetKind] {
        guard !layout.contains(kind), layout.count < NotchWidgetKind.maximumCount else { return layout }
        return layout + [kind]
    }

    static func removing(_ kind: NotchWidgetKind, from layout: [NotchWidgetKind]) -> [NotchWidgetKind] {
        layout.filter { $0 != kind }
    }

    /// Moves `kind` to the slot of `target` (dropping a widget on another one takes its place).
    static func moving(_ kind: NotchWidgetKind, to target: NotchWidgetKind, in layout: [NotchWidgetKind]) -> [NotchWidgetKind] {
        guard kind != target, let from = layout.firstIndex(of: kind), let to = layout.firstIndex(of: target) else {
            return layout
        }
        var result = layout
        result.remove(at: from)
        result.insert(kind, at: to)
        return result
    }
}
