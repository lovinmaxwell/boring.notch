//
//  GeneralSettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Defaults
import LaunchAtLogin
import SwiftUI

struct GeneralSettings: View {
    @State private var screens: [(uuid: String, name: String)] = NSScreen.screens.compactMap { screen in
        guard let uuid = screen.displayUUID else { return nil }
        return (uuid, screen.localizedName)
    }
    @State private var appLanguage = Bundle.main.bundleIdentifier.flatMap {
        (UserDefaults.standard.persistentDomain(forName: $0)?["AppleLanguages"] as? [String])?.first
    }.map(AppLanguage.init(rawValue:)) ?? .system
    @State private var pendingLanguage: AppLanguage?
    @ObservedObject var coordinator = BoringViewCoordinator.shared

    @Default(.displayMode) var displayMode
    @Default(.hideDockIcon) var hideDockIcon
    @ObservedObject var recordingManager = ScreenRecordingManager.shared
    @Default(.enableScreenRecordingDetection) var enableScreenRecordingDetection

    private let appLanguages = AppLanguage.allCases

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { Defaults[.menubarIcon] },
                    set: { Defaults[.menubarIcon] = $0 }
                )) {
                    Text("Show menu bar icon")
                }
                .tint(.effectiveAccent)
                .settingsSearchAnchor(SearchKey.menuBarIcon)
                Defaults.Toggle(key: .hideDockIcon) {
                    Text("Hide icon in Dock")
                }
                .onChange(of: hideDockIcon) {
                    NSApp.applyDockIconPreference()
                }
                LaunchAtLogin.Toggle() {
                    Text("Launch at login")
                }
                .settingsSearchAnchor(SearchKey.launchAtLogin)
                Picker("Language", selection: Binding(
                    get: { pendingLanguage ?? appLanguage },
                    set: { pendingLanguage = $0 == appLanguage ? nil : $0 }
                )) {
                    ForEach(appLanguages) { language in
                        Text(language.displayName).tag(language)
                    }
                    if !appLanguages.contains(appLanguage) {
                        Text(appLanguage.displayName).tag(appLanguage)
                }
                }
                .settingsSearchAnchor(SearchKey.language)
            } header: {
                Text("App")
            }

            Section {
                Picker("Display behavior", selection: $displayMode) {
                    ForEach(DisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .settingsSearchAnchor(SearchKey.displayBehavior)

                Picker("Preferred display", selection: $coordinator.preferredScreenUUID) {
                    ForEach(screens, id: \.uuid) { screen in
                        Text(screen.name).tag(screen.uuid as String?)
                    }
                }
                .onChange(of: NSScreen.screens) {
                    screens = NSScreen.screens.compactMap { screen in
                        guard let uuid = screen.displayUUID else { return nil }
                        return (uuid, screen.localizedName)
                    }
                }
                .disabled(displayMode == .activeDisplay || displayMode == .allDisplays)
                .settingsSearchAnchor(SearchKey.preferredDisplay)
            } header: {
                Text("Displays")
            }

            Section {
                Defaults.Toggle("Show time tab", key: .showTimeTab)
                    .settingsSearchAnchor(SearchKey.timeTab)
                Defaults.Toggle("Show date tab", key: .showDateTab)
                    .settingsSearchAnchor(SearchKey.dateTab)
            } header: {
                Text("Time & date")
            }

            Section {
                Defaults.Toggle("Enable Screen Recording Detection", key: .enableScreenRecordingDetection)
                Defaults.Toggle("Show Recording Indicator", key: .showRecordingIndicator)
                    .disabled(!enableScreenRecordingDetection)

                if recordingManager.isMonitoring {
                    HStack {
                        Text("Detection Status")
                        Spacer()
                        if recordingManager.isRecording {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 8, height: 8)
                                Text("Recording Detected")
                                    .foregroundColor(.red)
                            }
                        } else {
                            Text("Active - No Recording")
                                .foregroundColor(.green)
                        }
                    }
                }
            } header: {
                Text("Screen Recording Detection")
            } footer: {
                Text("Uses event-driven private APIs for real-time screen recording detection.")
            }
        }
        .toolbar {
            Button("Quit app") {
                NSApp.terminate(self)
            }
            .controlSize(.extraLarge)
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("General")
        .alert("Restart to apply language", isPresented: Binding(
            get: { pendingLanguage != nil },
            set: { if !$0 { pendingLanguage = nil } }
        ), presenting: pendingLanguage) { language in
            Button("Cancel", role: .cancel) {}
            Button("Restart Now") {
                Defaults[.appLanguage] = language
                language.applyAppleLanguagesOverride()
                appLanguage = language
                pendingLanguage = nil
                ApplicationRelauncher.restart(at: Bundle.main.bundleURL, reopenSettings: true)
            }
        } message: { _ in
            Text("Changing the app language requires restarting Boring Notch.")
        }
    }
}

extension GeneralSettings {
    enum SearchKey: String, SettingsSearchKey {
        case menuBarIcon
        case launchAtLogin
        case language
        case displayBehavior
        case preferredDisplay
        case timeTab
        case dateTab

        static let tab = SettingsTab.general

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .menuBarIcon: .init("Show menu bar icon", section: "App")
            case .launchAtLogin: .init("Launch at login", section: "App")
            case .language: .init("Language", section: "App")
            case .displayBehavior: .init("Display behavior", section: "Displays")
            case .preferredDisplay: .init("Preferred display", section: "Displays")
            case .timeTab: .init("Show time tab", section: "Time & date")
            case .dateTab: .init("Show date tab", section: "Time & date")
            }
        }
    }
}
