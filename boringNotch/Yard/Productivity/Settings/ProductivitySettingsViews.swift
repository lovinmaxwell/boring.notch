//
//  ProductivitySettingsViews.swift
//  Notchyard
//
//  Settings for Quick Notes, Timers, Scripts and the Cue Reader.
//

import AVFoundation
import Defaults
import Speech
import SwiftUI

struct QuickNotesSettingsView: View {
    @Default(.quickNotesEnabled) private var enabled

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .quickNotesEnabled) {
                    Text("Show Quick Notes workspace")
                }
                .settingsSearchAnchor(SearchKey.enable)
                HStack {
                    Text("Notes window")
                    Spacer()
                    Button("Open") { QuickNoteEditorModel.shared.show() }
                        .disabled(!enabled)
                }
                .settingsSearchAnchor(SearchKey.window)
            } header: {
                Text("General")
            } footer: {
                Text("Quick notes are kept in Notchyard's own storage on this Mac, separate from Apple Notes. Jot a line in the notch to start a note; open the notes window for bold, italic, lists and checkboxes.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Quick Notes")
    }

    enum SearchKey: String, SettingsSearchKey {
        case enable
        case window

        static let tab = SettingsTab.quickNotes

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enable: .init("Show Quick Notes workspace", section: "General", keywords: ["notes", "jot", "rich text"])
            case .window: .init("Notes window", section: "General", revealedBy: .enable)
            }
        }
    }
}

struct TimersSettingsView: View {
    @Default(.timersEnabled) private var enabled
    @Default(.timersSound) private var sound

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .timersEnabled) {
                    Text("Show Timers workspace")
                }
                .settingsSearchAnchor(SearchKey.enable)
                Defaults.Toggle(key: .timersShowInClosedNotch) {
                    Text("Show running timers in the closed notch")
                }
                .settingsSearchAnchor(SearchKey.closedNotch)
                .disabled(!enabled)
            } header: {
                Text("General")
            } footer: {
                Text("Run several countdowns at once. Turn the wheels with the scroll wheel, the trackpad or by dragging. When a timer ends, a card with Stop and Repeat appears in the open notch and closes itself after a minute.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            Section {
                Picker("Sound when a timer ends", selection: $sound) {
                    Text("None").tag("")
                    ForEach(TimerSound.systemSounds, id: \.self) { name in
                        Text(name).tag("system:\(name)")
                    }
                    if TimerSound.resolvedFileURL() != nil {
                        Text(TimerSound.resolvedFileURL()?.lastPathComponent ?? "").tag("file")
                    }
                }
                .settingsSearchAnchor(SearchKey.sound)
                HStack {
                    Button("Choose a sound file…") { TimerSound.chooseFile() }
                    Spacer()
                    Button("Play") { TimerSound.play(sound) }
                        .disabled(sound.isEmpty)
                }
            } header: {
                Text("Sound")
            }
            .disabled(!enabled)
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Timers")
    }

    enum SearchKey: String, SettingsSearchKey {
        case enable
        case closedNotch
        case sound

        static let tab = SettingsTab.timers

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enable: .init("Show Timers workspace", section: "General", keywords: ["countdown", "timer"])
            case .closedNotch: .init("Show running timers in the closed notch", section: "General")
            case .sound: .init("Sound when a timer ends", section: "Sound", keywords: ["alarm", "alert"])
            }
        }
    }
}

struct ScriptsSettingsView: View {
    @Default(.scriptsEnabled) private var enabled

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .scriptsEnabled) {
                    Text("Run my scripts from the notch")
                }
                .settingsSearchAnchor(SearchKey.enable)
                HStack {
                    Text("Scripts window")
                    Spacer()
                    Button("Open Scripts Folder") { ScriptLibrary.shared.openFolder() }
                    Button("Open") { ScriptsWindow.show() }
                }
                .disabled(!enabled)
                .settingsSearchAnchor(SearchKey.window)
            } header: {
                Text("General")
            } footer: {
                Text("Adds a Scripts workspace and widget. Notchyard lists the scripts you put in its scripts folder (~/Library/Application Scripts/\(Bundle.main.bundleIdentifier ?? "")): executable shell scripts, AppleScripts and Automator workflows. macOS runs them outside the App Sandbox with your full user rights, so only add scripts you trust. Notchyard can read that folder but never writes to it.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Scripts")
    }

    enum SearchKey: String, SettingsSearchKey {
        case enable
        case window

        static let tab = SettingsTab.scripts

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enable: .init("Run my scripts from the notch", section: "General", keywords: ["shell", "AppleScript", "Automator"])
            case .window: .init("Scripts window", section: "General")
            }
        }
    }
}

struct CueReaderSettingsView: View {
    @Default(.cueReaderEnabled) private var enabled
    @Default(.cueReaderVoiceFollow) private var voiceFollow
    @Default(.cueReaderWordsPerMinute) private var wordsPerMinute
    @Default(.cueReaderFontSize) private var fontSize
    @Default(.cueReaderPanelWidth) private var width
    @Default(.cueReaderPanelHeight) private var height
    @State private var speechStatus = SFSpeechRecognizer.authorizationStatus()

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .cueReaderEnabled) {
                    Text("Enable the Cue Reader")
                }
                .settingsSearchAnchor(SearchKey.enable)
                HStack {
                    Text("Script library")
                    Spacer()
                    Button("Open") { CueReaderLibraryModel.shared.show() }
                }
                .settingsSearchAnchor(SearchKey.library)
            } header: {
                Text("General")
            } footer: {
                Text("Reads a script from a panel just under the notch, close to the camera, so you keep looking at the lens. Scripts are kept on this Mac. Start reading from the library window or the Cue Reader widget.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            Section {
                Slider(value: $wordsPerMinute, in: 60...260, step: 10) {
                    Text("Speed: \(Int(wordsPerMinute)) words per minute")
                }
                .settingsSearchAnchor(SearchKey.speed)
                Slider(value: $fontSize, in: 14...48, step: 1) {
                    Text("Text size: \(Int(fontSize)) pt")
                }
                Slider(value: $width, in: 320...900, step: 10) {
                    Text("Panel width: \(Int(width)) pt")
                }
                Slider(value: $height, in: 110...420, step: 10) {
                    Text("Panel height: \(Int(height)) pt")
                }
                Defaults.Toggle(key: .cueReaderMirrored) {
                    Text("Mirror the text")
                }
                .settingsSearchAnchor(SearchKey.mirror)
            } header: {
                Text("Reading")
            }
            .disabled(!enabled)
            Section {
                Toggle(isOn: $voiceFollow) {
                    Text("Follow my voice")
                }
                .settingsSearchAnchor(SearchKey.voice)
                if speechStatus == .denied || speechStatus == .restricted {
                    Text("Speech recognition is turned off for Notchyard in System Settings › Privacy & Security › Speech Recognition.")
                        .foregroundStyle(.orange)
                        .font(.caption)
                }
            } header: {
                Text("Voice following")
            } footer: {
                Text("Instead of a fixed pace, the text moves on as you read it aloud. This uses the microphone and Apple's speech recognition, which macOS asks you to allow the first time you press play. Recognition runs only on this Mac (audio is never sent anywhere) and only while the panel is playing; if on-device recognition isn't available for your language, voice following doesn't start. The microphone turns off when you pause, close the panel, or recognition fails.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            .disabled(!enabled)
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Cue Reader")
        .onAppear { speechStatus = SFSpeechRecognizer.authorizationStatus() }
    }

    enum SearchKey: String, SettingsSearchKey {
        case enable
        case library
        case speed
        case mirror
        case voice

        static let tab = SettingsTab.cueReader

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enable: .init("Enable the Cue Reader", section: "General", keywords: ["teleprompter", "script", "camera"])
            case .library: .init("Script library", section: "General")
            case .speed: .init("Speed", section: "Reading", keywords: ["words per minute", "scroll"])
            case .mirror: .init("Mirror the text", section: "Reading")
            case .voice: .init("Follow my voice", section: "Voice following", keywords: ["speech", "microphone"])
            }
        }
    }
}
