//
//  generic.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Foundation
import Defaults

enum Style {
    case notch
    case floating
}

enum NotchState {
    case closed
    case open
}

enum NotchViews: String, CaseIterable, Identifiable, Defaults.Serializable {
    case music
    case calendar
    case shelf
    case todos
    case weather
    case stats
    case clipboard
    case notes
    case timer
    case screenTime
    /// Screenshots, OCR, colour picker and GIF recording (PR 1552).
    case capture
    /// Mac and AirPods / Bluetooth accessory batteries (PR 1752).
    case battery
    /// Verse of the day from bible-api.com (PR 1097).
    case bibleVerse
    /// Larger preview from the mirror camera (PR 1792).
    case camera
    /// History of the notifications mirrored in the notch (PR 899).
    case notifications
    /// Websites pinned for quick access (PR 1109).
    case dock
    /// Hardware brightness of external displays over DDC/CI (PR 1824).
    case display
    /// Daily planning / evening review workflow (PR 1438). Shown only while a session is
    /// presented, never as a tab.
    /// Current time, large (PR 1369).
    case time
    /// Today's date (PR 1369).
    case date
    /// A grid of small widgets, edited in place.
    case widgets
    /// Quick notes kept in the app's own storage.
    case quickNotes
    /// Several countdown timers at once.
    case timers
    /// The user's scripts from the Application Scripts folder.
    case scripts
    /// Coding agent sessions, permission requests and usage.
    case agents
    /// A shell run by the helper.
    case terminal
    /// Favourite Shortcuts to run.
    case shortcuts
    case dailyPlanning

    var id: String { self.rawValue }

    /// Legacy value stored by older builds, where the music player and the
    /// calendar shared a single "home" tab. Persisted preferences holding it
    /// resolve back to the music tab.
    init(from rawValue: String) {
        self = NotchViews(legacyRawValue: rawValue) ?? .music
    }

    private init?(legacyRawValue: String) {
        switch legacyRawValue {
        case "music", "home", "Home":
            self = .music
        case "calendar", "Calendar":
            self = .calendar
        case "shelf", "Shelf":
            self = .shelf
        case "todos":
            self = .todos
        case "weather":
            self = .weather
        case "stats":
            self = .stats
        case "clipboard", "Clipboard":
            self = .clipboard
        case "notes":
            self = .notes
        case "timer", "Timer":
            self = .timer
        case "screenTime":
            self = .screenTime
        case "capture":
            self = .capture
        case "battery":
            self = .battery
        case "bibleVerse":
            self = .bibleVerse
        case "camera":
            self = .camera
        case "notifications":
            self = .notifications
        case "dock":
            self = .dock
        case "display":
            self = .display
        case "time":
            self = .time
        case "date":
            self = .date
        case "widgets":
            self = .widgets
        case "quickNotes":
            self = .quickNotes
        case "timers":
            self = .timers
        case "scripts":
            self = .scripts
        case "agents":
            self = .agents
        case "terminal":
            self = .terminal
        case "shortcuts":
            self = .shortcuts
        case "dailyPlanning":
            self = .dailyPlanning
        default:
            return nil
        }
    }

    var localizedTitle: LocalizedStringResource {
        switch self {
        case .music:
            "Music"
        case .calendar:
            "Calendar"
        case .shelf:
            "Shelf"
        case .todos:
            "Todos"
        case .weather:
            "Weather"
        case .stats:
            "Stats"
        case .clipboard:
            "Clipboard"
        case .notes:
            "Notes"
        case .timer:
            "Timer"
        case .screenTime:
            "Screen Time"
        case .capture:
            "Capture"
        case .battery:
            "Battery"
        case .bibleVerse:
            "Verse"
        case .camera:
            "Camera"
        case .notifications:
            "Notifications"
        case .dock:
            "Dock"
        case .display:
            "Display"
        case .time:
            "Time"
        case .date:
            "Date"
        case .widgets:
            "Widgets"
        case .quickNotes:
            "Quick Notes"
        case .timers:
            "Timers"
        case .scripts:
            "Scripts"
        case .agents:
            "Agents"
        case .terminal:
            "Terminal"
        case .shortcuts:
            "Shortcuts"
        case .dailyPlanning:
            "Planning"
        }
    }

    var tabIcon: String {
        switch self {
        case .music:
            "music.note"
        case .calendar:
            "calendar"
        case .shelf:
            "tray.fill"
        case .todos:
            "checklist"
        case .weather:
            "cloud.sun.fill"
        case .stats:
            "cpu"
        case .clipboard:
            "doc.on.clipboard"
        case .notes:
            "note.text"
        case .timer:
            "timer"
        case .screenTime:
            "hourglass"
        case .capture:
            "camera.viewfinder"
        case .battery:
            "battery.100percent"
        case .bibleVerse:
            "book.closed.fill"
        case .camera:
            "web.camera"
        case .notifications:
            "bell.fill"
        case .dock:
            "bookmark.fill"
        case .display:
            "sun.max.fill"
        case .time:
            "clock.fill"
        case .date:
            "calendar.day.timeline.left"
        case .widgets:
            "square.grid.2x2.fill"
        case .quickNotes:
            "square.and.pencil"
        case .timers:
            "timer.circle.fill"
        case .scripts:
            "chevron.left.forwardslash.chevron.right"
        case .agents:
            "terminal.fill"
        case .terminal:
            "apple.terminal.fill"
        case .shortcuts:
            "bolt.circle.fill"
        case .dailyPlanning:
            "sun.horizon"
        }
    }

    /// Whether this tab is currently available. Music is always available;
    /// the calendar and shelf each have their own enable toggle in Settings.
    var isEnabled: Bool {
        switch self {
        case .music:
            return true
        case .calendar:
            return Defaults[.showCalendar]
        case .shelf:
            return Defaults[.boringShelf]
        case .todos:
            return Defaults[.showTodosTab]
        case .weather:
            return Defaults[.showWeather]
        case .stats:
            return Defaults[.systemStatsEnabled]
        case .clipboard:
            return Defaults[.clipboardHistoryEnabled]
        case .notes:
            return Defaults[.enableNotes]
        case .timer:
            return Defaults[.enablePomodoro]
        case .screenTime:
            return Defaults[.screenTimeEnabled]
        case .capture:
            return Defaults[.captureEnabled]
        case .battery:
            return Defaults[.showBatteryPage]
        case .bibleVerse:
            return Defaults[.showBibleVerse]
        case .camera:
            return Defaults[.showCameraTab]
        case .notifications:
            // The history only fills while banners are mirrored.
            return Defaults[.notificationHistoryEnabled] && Defaults[.notificationLiveActivity]
        case .dock:
            return Defaults[.showDock]
        case .display:
            return Defaults[.showDisplayTab]
        case .time:
            return Defaults[.showTimeTab]
        case .date:
            return Defaults[.showDateTab]
        case .widgets:
            return Defaults[.showWidgetsTab]
        case .quickNotes:
            return Defaults[.quickNotesEnabled]
        case .timers:
            return Defaults[.timersEnabled]
        case .scripts:
            return Defaults[.scriptsEnabled]
        case .agents:
            return Defaults[.agentsEnabled]
        case .terminal:
            return Defaults[.showTerminalTab]
        case .shortcuts:
            return Defaults[.showShortcutsTab]
        case .dailyPlanning:
            return false
        }
    }

    static var enabledViews: [NotchViews] {
        allCases.filter(\.isEnabled)
    }
}

enum MirrorShapeEnum: String, Defaults.Serializable {
    case rectangle = "Rectangular"
    case circle = "Circular"
}

enum WindowHeightMode: String, Defaults.Serializable {
    case matchMenuBar = "Match menu bar height"
    case matchRealNotchSize = "Match real notch height"
    case custom = "Custom height"
}

enum SliderColorEnum: String, CaseIterable, Defaults.Serializable {
    case white
    case albumArt
    case accent

    init?(rawValue: String) {
        switch rawValue {
        case "white", "White": self = .white
        case "albumArt", "Match album art": self = .albumArt
        case "accent", "Accent color": self = .accent
        default: return nil
        }
    }

    var localizedString: String {
        switch self {
        case .white:
            return String(localized: "White", comment: "Slider color option: white")
        case .albumArt:
            return String(localized: "Match album art", comment: "Slider color option: match album art")
        case .accent:
            return String(localized: "Accent color", comment: "Slider color option: accent color")
        }
    }
}

enum NotchFinish: String, CaseIterable, Defaults.Serializable {
    case black = "Black"
    case liquidGlass = "Liquid Glass"
    case dynamicGlass = "Dynamic Glass"
}

enum WeekStartDay: String, CaseIterable, Identifiable, Defaults.Serializable {
    case system
    case sunday
    case monday
    case tuesday
    case wednesday
    case thursday
    case friday
    case saturday

    var id: String { rawValue }

    /// Calendar.firstWeekday convention: 1 = Sunday … 7 = Saturday
    var firstWeekday: Int {
        switch self {
        case .system: return Calendar.current.firstWeekday
        case .sunday: return 1
        case .monday: return 2
        case .tuesday: return 3
        case .wednesday: return 4
        case .thursday: return 5
        case .friday: return 6
        case .saturday: return 7
        }
    }

    /// Display name. Specific weekdays use the system's localized weekday names
    /// (Apple-provided via Calendar — no custom strings). The system option shows
    /// the resolved first weekday in parentheses, mirroring the macOS Calendar app.
    var localizedString: String {
        let symbols = Calendar.current.weekdaySymbols  // localized full names; index 0 = Sunday
        guard !symbols.isEmpty else { return rawValue }
        if self == .system {
            let systemName = symbols[(Calendar.current.firstWeekday - 1) % symbols.count]
            let label = NSLocalizedString("System Setting", comment: "Week starts on: follow the macOS system setting")
            return "\(label) (\(systemName))"
        }
        return symbols[(firstWeekday - 1) % symbols.count]
    }
}

/// Open-notch size of the Apple Notes tab (PR 1500): the list and the editor need more room
/// than the other tabs.
enum NotesLayoutState: Equatable {
    case list
    case editor

    var preferredSize: CGSize {
        switch self {
        case .list:
            return CGSize(width: 700, height: 360)
        case .editor:
            return CGSize(width: 700, height: 440)
        }
    }
}
