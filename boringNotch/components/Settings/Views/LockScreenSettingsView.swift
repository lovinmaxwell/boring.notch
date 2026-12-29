//
//  LockScreenSettingsView.swift
//  Notchyard
//
//  Lock-screen widgets and the unlock sound.
//

import AppKit
import Defaults
import SwiftUI
import UniformTypeIdentifiers

struct LockScreenSettingsView: View {
    @Default(.showOnLockScreen) private var showOnLockScreen
    @Default(.enableUnlockAnimation) private var enableUnlockAnimation
    @Default(.lockScreenInfoRow) private var infoRow
    @Default(.lockScreenWidgetSide) private var side
    @Default(.unlockSoundEnabled) private var unlockSoundEnabled
    @Default(.unlockSoundUsesCustomFile) private var usesCustomFile
    @Default(.unlockSoundCustomFileName) private var customFileName
    @Default(.unlockSoundSystemName) private var systemSoundName
    @Default(.unlockSoundVolume) private var volume
    @State private var systemSounds: [String] = []
    @State private var importError: String?

    /// The picker's value: a system sound name, or `customTag` for the user's own file.
    private static let customTag = "\u{0}custom"

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showOnLockScreen) {
                    Text("Show notch on lock screen")
                }
            } footer: {
                Text("The widgets below appear only while the notch is shown on the lock screen.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }

            widgetsSection
            unlockSoundSection
        }
        .onAppear { systemSounds = UnlockSoundPlayer.systemSoundNames() }
        .accentColor(.effectiveAccent)
        .navigationTitle("Lock Screen")
    }

    private var widgetsSection: some View {
        Section {
            Defaults.Toggle(key: .lockScreenMusicCard) {
                Text("Music card")
            }
            .settingsSearchAnchor(SearchKey.musicCard)
            Defaults.Toggle(key: .lockScreenInfoRow) {
                Text("Widget row")
            }
            .settingsSearchAnchor(SearchKey.infoRow)
            if infoRow {
                Defaults.Toggle(key: .lockScreenInfoClock) { Text("Clock and date") }
                    .padding(.leading, 16)
                Defaults.Toggle(key: .lockScreenInfoBattery) { Text("Battery") }
                    .padding(.leading, 16)
                Defaults.Toggle(key: .lockScreenInfoNextEvent) { Text("Next event") }
                    .padding(.leading, 16)
            }
            Picker("Position", selection: $side) {
                ForEach(LockScreenWidgetSide.allCases) { side in
                    Text(side.title).tag(side)
                }
            }
            .settingsSearchAnchor(SearchKey.position)
            Defaults.Toggle(key: .lockScreenHidePrivateDetails) {
                Text("Hide private details while locked")
            }
            .settingsSearchAnchor(SearchKey.hidePrivate)
        } header: {
            Text("Widgets")
        } footer: {
            Text(
                "The music card shows what is playing with play, pause and skip buttons; anyone at your Mac can use them while it is locked. The widget row shows the time, your battery and your next event from the calendars chosen in Calendar settings. With private details hidden, song titles, artwork and event names stay off the lock screen.",
                comment: "Footer explaining the lock-screen widgets."
            )
            .foregroundStyle(.secondary)
            .font(.caption)
        }
        .disabled(!showOnLockScreen)
    }

    private var unlockSoundSection: some View {
        Section {
            Defaults.Toggle(key: .unlockSoundEnabled) {
                Text("Play a sound when the lock opens")
            }
            .settingsSearchAnchor(SearchKey.unlockSound)

            if unlockSoundEnabled {
                Picker("Sound", selection: soundSelection) {
                    ForEach(systemSounds, id: \.self) { name in
                        Text(name).tag(name)
                    }
                    if customFileName != nil {
                        Divider()
                        Text("Your file").tag(Self.customTag)
                    }
                }

                HStack {
                    Button("Choose File…") { chooseFile() }
                    if customFileName != nil {
                        Button("Remove File") { UnlockSoundPlayer.shared.removeCustomFile() }
                    }
                    Spacer()
                    Button {
                        UnlockSoundPlayer.shared.play()
                    } label: {
                        Label("Preview", systemImage: "play.fill")
                    }
                }

                HStack {
                    Text("Volume")
                    Slider(value: $volume, in: 0...1)
                }

                if let importError {
                    Text(importError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("Unlock sound")
        } footer: {
            Text(
                enableUnlockAnimation
                    ? "Plays as the padlock in the notch opens after you unlock. Your own file must be a sound of 10 seconds or less; a copy is kept in the app's folder."
                    : "Turn on \"Lock animation on unlock\" in Notch settings: the sound plays with that animation.",
                comment: "Footer explaining the unlock sound."
            )
            .foregroundStyle(.secondary)
            .font(.caption)
        }
    }

    private var soundSelection: Binding<String> {
        Binding(
            get: { usesCustomFile && customFileName != nil ? Self.customTag : systemSoundName },
            set: { value in
                if value == Self.customTag {
                    usesCustomFile = true
                } else {
                    usesCustomFile = false
                    systemSoundName = value
                }
            }
        )
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = UnlockSoundFileCheck.allowedExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.message = String(localized: "Choose a short sound to play when you unlock.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try UnlockSoundPlayer.shared.importCustomFile(from: url)
            importError = nil
        } catch let problem as UnlockSoundFileCheck.Problem {
            importError = problem.message
        } catch {
            importError = String(localized: "The file could not be copied.")
        }
    }
}

extension LockScreenSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case musicCard
        case infoRow
        case position
        case hidePrivate
        case unlockSound

        static let tab = SettingsTab.lockScreen

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .musicCard:
                .init("Music card", section: "Widgets", keywords: ["lock screen", "now playing"])
            case .infoRow:
                .init("Widget row", section: "Widgets", keywords: ["lock screen", "clock", "battery", "event"])
            case .position: .init("Position", section: "Widgets", keywords: ["lock screen"])
            case .hidePrivate:
                .init("Hide private details while locked", section: "Widgets", keywords: ["privacy"])
            case .unlockSound:
                .init("Play a sound when the lock opens", section: "Unlock sound", keywords: ["unlock", "sound"])
            }
        }
    }
}
