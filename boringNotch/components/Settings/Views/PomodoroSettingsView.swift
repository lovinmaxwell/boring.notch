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
        }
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
}

extension PomodoroSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case enableTimer
        case closedNotchCountdown
        case durations
        case autoStart
        case blockApps

        static let tab = SettingsTab.timer

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableTimer: .init("Enable focus timer", section: "General")
            case .closedNotchCountdown: .init("Show countdown in closed notch", section: "General")
            case .durations: .init("Focus duration", section: "Durations")
            case .autoStart: .init("Automatically start the next phase", section: "Behavior")
            case .blockApps: .init("Hide distracting apps during focus sessions", section: "Distracting apps")
            }
        }
    }
}
