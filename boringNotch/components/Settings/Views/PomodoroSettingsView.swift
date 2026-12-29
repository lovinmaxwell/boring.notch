//
//  PomodoroSettingsView.swift
//  boringNotch
//

import Defaults
import SwiftUI
import UniformTypeIdentifiers

struct PomodoroSettingsView: View {
    @Default(.enablePomodoro) var enablePomodoro
    @Default(.pomodoroFocusMinutes) var focusMinutes
    @Default(.pomodoroShortBreakMinutes) var shortBreakMinutes
    @Default(.pomodoroLongBreakMinutes) var longBreakMinutes
    @Default(.pomodoroSessionsBeforeLongBreak) var sessionsBeforeLongBreak
    @Default(.pomodoroBlockApps) var blockApps
    @Default(.pomodoroBlockedApps) var blockedApps
    @Default(.pomodoroShowStats) var showStats
    @ObservedObject private var pomodoro = PomodoroManager.shared

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .enablePomodoro) {
                    Text("Enable focus timer")
                }
                .settingsSearchAnchor(SearchKey.enableTimer)
                Defaults.Toggle(key: .pomodoroShowInClosedNotch) {
                    Text("Show countdown in closed notch")
                }
                .settingsSearchAnchor(SearchKey.closedNotchCountdown)
                .disabled(!enablePomodoro)
            } header: {
                Text("General")
            } footer: {
                Text(
                    "Adds a Timer tab to the open notch. A running timer sits in front of the music live activity; swipe to switch between them.",
                    comment: "Footer explaining where the focus timer appears."
                )
                .foregroundStyle(.secondary)
                .font(.caption)
            }
            Section {
                Stepper(value: $focusMinutes, in: 1...120) {
                    Text("Focus: \(focusMinutes) min", comment: "Focus session length in minutes.")
                }
                .settingsSearchAnchor(SearchKey.durations)
                Stepper(value: $shortBreakMinutes, in: 1...60) {
                    Text("Short break: \(shortBreakMinutes) min", comment: "Short break length in minutes.")
                }
                Stepper(value: $longBreakMinutes, in: 1...90) {
                    Text("Long break: \(longBreakMinutes) min", comment: "Long break length in minutes.")
                }
                Stepper(value: $sessionsBeforeLongBreak, in: 1...12) {
                    Text("Long break after \(sessionsBeforeLongBreak) sessions", comment: "Number of focus sessions before a long break.")
                }
            } header: {
                Text("Durations")
            }
            .disabled(!enablePomodoro)
            Section {
                Defaults.Toggle(key: .pomodoroAutoStartNext) {
                    Text("Automatically start the next phase")
                }
                .settingsSearchAnchor(SearchKey.autoStart)
                Defaults.Toggle(key: .pomodoroPlaySound) {
                    Text("Play a sound when a phase ends")
                }
            } header: {
                Text("Behavior")
            }
            .disabled(!enablePomodoro)
            blockAppsSection
            Section {
                Defaults.Toggle(key: .pomodoroAmbientSounds) {
                    Text("Show focus sounds")
                }
                .settingsSearchAnchor(SearchKey.focusSounds)
            } header: {
                Text("Focus sounds")
            } footer: {
                Text(
                    "Adds a row of soundscapes (noise, rain, ocean and binaural beats) to the Timer tab. They are generated on this Mac and need no network access. The last button plays your own audio files instead; right-click it to choose them.",
                    comment: "Footer explaining the focus sounds option."
                )
                .foregroundStyle(.secondary)
                .font(.caption)
            }
            .disabled(!enablePomodoro)
            Section {
                Defaults.Toggle(key: .pomodoroShowStats) {
                    Text("Track focus statistics")
                }
                .settingsSearchAnchor(SearchKey.statistics)
                if showStats {
                    HStack {
                        statTile(
                            title: String(localized: "Today"),
                            total: pomodoro.today
                        )
                        Divider().frame(height: 32)
                        statTile(
                            title: String(localized: "Last 7 days"),
                            total: pomodoro.weekTotal
                        )
                    }
                    Button(role: .destructive) {
                        pomodoro.resetStats()
                    } label: {
                        Text("Reset statistics")
                    }
                }
            } header: {
                Text("Statistics")
            } footer: {
                Text(
                    "Records completed focus sessions on this Mac and shows today's focus time on the Timer tab.",
                    comment: "Footer explaining focus statistics."
                )
                .foregroundStyle(.secondary)
                .font(.caption)
            }
            .disabled(!enablePomodoro)
        }
        .onAppear { pomodoro.refreshStats() }
        .accentColor(.effectiveAccent)
        .navigationTitle("Timer")
    }

    // MARK: - Distracting apps

    private var blockAppsSection: some View {
        Section {
            Defaults.Toggle(key: .pomodoroBlockApps) {
                Text("Hide distracting apps during focus sessions")
            }
            .settingsSearchAnchor(SearchKey.blockApps)
            Group {
                ForEach(listedApps, id: \.self) { bundleID in
                    Toggle(isOn: appBinding(bundleID)) {
                        HStack {
                            appIcon(for: bundleID)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 20, height: 20)
                            Text(appName(for: bundleID))
                        }
                    }
                }
                Button("Choose an app…") { chooseApps() }
            }
            .disabled(!blockApps)
        } header: {
            Text("Distracting apps")
        } footer: {
            Text(
                "Checked apps are hidden, not quit, while a focus session is running, and again whenever they come to the front. You can bring them back at any time. Browsers are never hidden.",
                comment: "Footer explaining how focus-session app blocking works."
            )
            .foregroundStyle(.secondary)
            .font(.caption)
        }
        .disabled(!enablePomodoro)
    }

    /// Installed suggestions plus every app the user added, so unchecking a
    /// suggestion keeps it in the list.
    private var listedApps: [String] {
        let suggested = DistractionBlocklist.suggestedApps.map(\.bundleID)
            .filter { blockedApps.contains($0) || NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        let custom = blockedApps.subtracting(suggested).sorted {
            appName(for: $0).localizedCaseInsensitiveCompare(appName(for: $1)) == .orderedAscending
        }
        return suggested + custom
    }

    private func appBinding(_ bundleID: String) -> Binding<Bool> {
        Binding(
            get: { blockedApps.contains(bundleID) },
            set: { on in
                if on { blockedApps.insert(bundleID) } else { blockedApps.remove(bundleID) }
            }
        )
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = String(localized: "Add", comment: "Open panel button: add the chosen apps to the focus blocklist")

        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier,
                  !DistractionBlocklist.isBrowser(normalizeBundleIdentifier(bundleID))
            else { continue }
            blockedApps.insert(bundleID)
        }
    }

    private func appName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    private func statTile(title: String, total: PomodoroDayStat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(PomodoroView.focusTimeString(total.focusSeconds)).font(.title3).fontWeight(.semibold)
            Text("\(total.sessions) sessions", comment: "Number of completed focus sessions.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PomodoroSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case enableTimer
        case closedNotchCountdown
        case durations
        case autoStart
        case blockApps
        case focusSounds
        case statistics

        static let tab = SettingsTab.timer

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableTimer: .init("Enable focus timer", section: "General")
            case .closedNotchCountdown: .init("Show countdown in closed notch", section: "General")
            case .durations: .init("Focus duration", section: "Durations")
            case .autoStart: .init("Automatically start the next phase", section: "Behavior")
            case .blockApps: .init("Hide distracting apps during focus sessions", section: "Distracting apps")
            case .focusSounds: .init("Show focus sounds", section: "Focus sounds")
            case .statistics: .init("Track focus statistics", section: "Statistics")
            }
        }
    }
}
