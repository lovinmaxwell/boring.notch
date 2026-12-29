//
//  SettingsTab.swift
//  boringNotch
//

import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case notch
    case lockScreen
    case appearance
    case media
    case spotify
    case visualizer
    case calendar
    case calendarLayout
    case dailyPlanning
    case notes
    case quickNotes
    case keepAwake
    case wellness
    case agents
    case shelf
    case dock
    case todos
    case weather
    case stats
    case clipboard
    case timer
    case timers
    case scripts
    case cueReader
    case screenTime
    case capture
    case mirror
    case battery
    case osd
    case externalDisplay
    case notifications
    case liveActivities
    case extensions
    case terminal
    case runShortcuts
    case shortcuts
    case about

    enum Icon {
        case system(String)
        case custom(String)
    }

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .general: "General"
        case .notch: "Notch"
        case .lockScreen: "Lock Screen"
        case .appearance: "Appearance"
        case .media: "Media"
        case .spotify: "Spotify"
        case .visualizer: "Visualizer"
        case .calendar: "Calendar"
        case .calendarLayout: "Calendar Layout"
        case .dailyPlanning: "Planning & Review"
        case .notes: "Notes"
        case .quickNotes: "Quick Notes"
        case .keepAwake: "Keep Awake"
        case .wellness: "Wellness"
        case .agents: "Agents"
        case .shelf: "Shelf"
        case .dock: "Dock"
        case .todos: "Todos"
        case .weather: "Weather"
        case .stats: "System Stats"
        case .clipboard: "Clipboard"
        case .timer: "Timer"
        case .timers: "Timers"
        case .scripts: "Scripts"
        case .cueReader: "Cue Reader"
        case .screenTime: "Screen Time"
        case .capture: "Capture"
        case .mirror: "Mirror"
        case .battery: "Battery"
        case .osd: "OSD"
        case .externalDisplay: "External Display"
        case .notifications: "Notifications"
        case .liveActivities: "Live Activities"
        case .extensions: "Extensions"
        case .terminal: "Terminal"
        case .runShortcuts: "Run Shortcuts"
        case .shortcuts: "Shortcuts"
        case .about: "About"
        }
    }

    var icon: Icon {
        switch self {
        case .general: .system("gear")
        case .notch: .custom("notch")
        case .lockScreen: .system("lock.fill")
        case .appearance: .system("paintbrush")
        case .media: .system("play.rectangle")
        case .spotify: .system("music.note.list")
        case .visualizer: .system("waveform")
        case .calendar: .system("calendar")
        case .calendarLayout: .system("arrow.left.and.right")
        case .dailyPlanning: .system("sun.horizon")
        case .notes: .system("note.text")
        case .quickNotes: .system("square.and.pencil")
        case .keepAwake: .system("cup.and.heat.waves")
        case .wellness: .system("eye")
        case .agents: .system("terminal.fill")
        case .shelf: .system("tray.and.arrow.down")
        case .dock: .system("bookmark.fill")
        case .todos: .system("checklist")
        case .weather: .system("cloud.sun.fill")
        case .stats: .system("cpu")
        case .clipboard: .system("doc.on.clipboard")
        case .timer: .system("timer")
        case .timers: .system("timer.circle")
        case .scripts: .system("chevron.left.forwardslash.chevron.right")
        case .cueReader: .system("text.alignleft")
        case .screenTime: .system("hourglass")
        case .capture: .system("camera.viewfinder")
        case .mirror: .system("video")
        case .battery: .system("battery.100.bolt")
        case .osd: .system("dial.medium.fill")
        case .externalDisplay: .system("display")
        case .notifications: .system("bell.badge")
        case .liveActivities: .system("sparkles.rectangle.stack")
        case .extensions: .system("puzzlepiece.extension")
        case .terminal: .system("apple.terminal")
        case .runShortcuts: .system("bolt.circle")
        case .shortcuts: .system("keyboard")
        case .about: .system("info.circle")
        }
    }
}

extension SettingsTab {
    // The switch lists every tab on purpose: a new tab does not compile until it is decided here.
    var searchEntries: [SettingsSearchEntry] {
        switch self {
        case .general: GeneralSettings.SearchKey.entries
        case .notch: NotchSettingsView.SearchKey.entries
        case .lockScreen: LockScreenSettingsView.SearchKey.entries
        case .appearance: AppearanceSettingsView.SearchKey.entries
        case .media: MediaSettingsView.SearchKey.entries
        case .spotify: SpotifySettings.SearchKey.entries
        case .visualizer: VisualizerSettingsView.SearchKey.entries
        case .calendar: CalendarSettings.SearchKey.entries
        case .calendarLayout: CalendarLayoutSettings.SearchKey.entries
        case .dailyPlanning: DailyPlanningSettingsView.SearchKey.entries
        case .notes: NotesSettings.SearchKey.entries
        case .quickNotes: QuickNotesSettingsView.SearchKey.entries
        case .keepAwake: KeepAwake.SearchKey.entries
        case .wellness: WellnessSettings.SearchKey.entries
        case .agents: AgentsSettingsView.SearchKey.entries
        case .shelf: ShelfSettingsView.SearchKey.entries
        case .dock: DockSettingsView.SearchKey.entries
        case .todos: TodoSettings.SearchKey.entries
        case .weather: WeatherSettings.SearchKey.entries
        case .stats: SystemStatsSettingsView.SearchKey.entries
        case .clipboard: ClipboardSettings.SearchKey.entries
        case .timer: PomodoroSettingsView.SearchKey.entries
        case .timers: TimersSettingsView.SearchKey.entries
        case .scripts: ScriptsSettingsView.SearchKey.entries
        case .cueReader: CueReaderSettingsView.SearchKey.entries
        case .screenTime: ScreenTimeSettings.SearchKey.entries
        case .capture: CaptureSettingsView.SearchKey.entries
        case .mirror: WebcamSettingsView.SearchKey.entries
        case .battery: BatterySettingsView.SearchKey.entries
        case .osd: OSDSettings.SearchKey.entries
        case .externalDisplay: ExternalDisplaySettings.SearchKey.entries
        case .notifications: NotificationSettingsView.SearchKey.entries
        case .liveActivities: LiveActivitySettingsView.SearchKey.entries
        case .extensions: ExtensionsSettingsView.SearchKey.entries
        case .terminal: TerminalSettingsView.SearchKey.entries
        case .runShortcuts: RunShortcutsSettingsView.SearchKey.entries
        case .shortcuts: ShortcutsSettingsView.SearchKey.entries
        case .about: []
        }
    }
}

struct SettingsTabLabel: View {
    let tab: SettingsTab

    var body: some View {
        Label {
            Text(tab.title)
        } icon: {
            switch tab.icon {
            case .system(let imageName):
                Image(systemName: imageName)

            case .custom(let imageName):
                Image(imageName)
            }
        }
    }
}
