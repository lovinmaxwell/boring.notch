//
//  WellnessSettingsView.swift
//  boringNotch
//
//  Settings for the 20-20-20 eye-break reminders.
//

import Defaults
import SwiftUI

struct WellnessSettings: View {
    @Default(.eyeBreakEnabled) var eyeBreakEnabled
    @Default(.eyeBreakIntervalMinutes) var eyeBreakIntervalMinutes
    @Default(.eyeBreakDurationSeconds) var eyeBreakDurationSeconds
    @Default(.eyeBreakSnoozeMinutes) var eyeBreakSnoozeMinutes
#if DEBUG
    @ObservedObject var eyeBreakReminder = EyeBreakReminderManager.shared
#endif

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .eyeBreakEnabled) {
                    Text("Enable eye-break reminders")
                }
                .settingsSearchAnchor(SearchKey.enableEyeBreak)
            } footer: {
                Text("Uses the 20-20-20 rule to reduce eye strain: every 20 minutes, look 20 feet away for 20 seconds. The break counts down in the closed notch; open the notch to skip or snooze it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Stepper(value: $eyeBreakIntervalMinutes, in: 5...120, step: 1) {
                    HStack {
                        Text("Active interval")
                        Spacer()
                        Text("\(eyeBreakIntervalMinutes) min")
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsSearchAnchor(SearchKey.interval)

                Stepper(value: $eyeBreakDurationSeconds, in: 5...120, step: 1) {
                    HStack {
                        Text("Break countdown")
                        Spacer()
                        Text("\(eyeBreakDurationSeconds) sec")
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsSearchAnchor(SearchKey.duration)

                Stepper(value: $eyeBreakSnoozeMinutes, in: 1...60, step: 1) {
                    HStack {
                        Text("Snooze duration")
                        Spacer()
                        Text("\(eyeBreakSnoozeMinutes) min")
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsSearchAnchor(SearchKey.snooze)

                Defaults.Toggle(key: .eyeBreakSoundEnabled) {
                    Text("Play sound for reminder and completion")
                }
                .settingsSearchAnchor(SearchKey.sound)

                Defaults.Toggle(key: .eyeBreakPauseMediaOnPopup) {
                    Text("Pause media when reminder appears")
                }
                .settingsSearchAnchor(SearchKey.pauseMedia)
            } header: {
                Text("Reminder settings")
            }
            .disabled(!eyeBreakEnabled)

#if DEBUG
            Section {
                HStack {
                    Text("Active timer")
                    Spacer()
                    Text(formattedDuration(eyeBreakReminder.debugState.activeSecondsAccumulated))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                HStack {
                    Text("Counting time")
                    Spacer()
                    Text(eyeBreakReminder.debugState.isAccruingActiveTime ? "Yes" : "No")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Due pending")
                    Spacer()
                    Text(eyeBreakReminder.debugState.duePending ? "Yes" : "No")
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button("Trigger now") {
                        eyeBreakReminder.debugTriggerReminderNow()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Reset") {
                        eyeBreakReminder.debugResetState()
                    }
                    .buttonStyle(.bordered)
                }
            } header: {
                Text("Debug")
            } footer: {
                Text("Available only in DEBUG builds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!eyeBreakEnabled)
#endif
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Wellness")
    }

#if DEBUG
    private func formattedDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let remaining = clamped % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, remaining)
    }
#endif
}

extension WellnessSettings {
    enum SearchKey: String, SettingsSearchKey {
        case enableEyeBreak
        case interval
        case duration
        case snooze
        case sound
        case pauseMedia

        static let tab = SettingsTab.wellness

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableEyeBreak:
                .init("Enable eye-break reminders", keywords: ["20-20-20", "eye strain", "break"])
            case .interval: .init("Active interval", section: "Reminder settings")
            case .duration: .init("Break countdown", section: "Reminder settings")
            case .snooze: .init("Snooze duration", section: "Reminder settings")
            case .sound: .init("Play sound for reminder and completion", section: "Reminder settings")
            case .pauseMedia: .init("Pause media when reminder appears", section: "Reminder settings")
            }
        }
    }
}
