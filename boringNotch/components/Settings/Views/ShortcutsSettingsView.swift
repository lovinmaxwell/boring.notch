//
//  ShortcutsSettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import KeyboardShortcuts
import SwiftUI

struct ShortcutsSettingsView: View {
    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Toggle Notch Open:", name: .toggleNotchOpen)
                    .settingsSearchAnchor(SearchKey.toggleNotchOpen)
                KeyboardShortcuts.Recorder("Open Clipboard History:", name: .openClipboardHistory)
                    .settingsSearchAnchor(SearchKey.openClipboardHistory)
                KeyboardShortcuts.Recorder("Open Clipboard Strip:", name: .openClipboardShelf)
                    .settingsSearchAnchor(SearchKey.openClipboardShelf)
            } header: {
                Text("Notch")
            }
            Section {
                KeyboardShortcuts.Recorder("Start/Pause Timer:", name: .togglePomodoro)
            } header: {
                Text("Timer")
            }
            Section {
                KeyboardShortcuts.Recorder("Open Todos:", name: .openTodos)
                    .settingsSearchAnchor(SearchKey.openTodos)
            } header: {
                Text("Todos")
            }
            Section {
                KeyboardShortcuts.Recorder("Toggle Sneak Peek:", name: .toggleSneakPeek)
                    .settingsSearchAnchor(SearchKey.toggleSneakPeek)
            } header: {
                Text("Media")
            } footer: {
                Text(
                    "Sneak Peek shows the media title and artist under the notch for a few seconds."
                )
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .font(.caption)
            }
            Section {
                KeyboardShortcuts.Recorder("Toggle Microphone:", name: .toggleMicrophone)
            } header: {
                Text("System")
            }
            WorkspaceShortcutsSection()
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Shortcuts")
    }
}

extension ShortcutsSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case toggleNotchOpen
        case openClipboardHistory
        case openClipboardShelf
        case toggleSneakPeek
        case openTodos

        static let tab = SettingsTab.shortcuts

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .toggleNotchOpen: .init("Toggle Notch Open:", section: "Notch")
            case .openClipboardHistory: .init("Open Clipboard History:", section: "Notch")
            case .openClipboardShelf: .init("Open Clipboard Strip:", section: "Notch")
            case .toggleSneakPeek: .init("Toggle Sneak Peek:", section: "Media")
            case .openTodos: .init("Open Todos:", section: "Todos")
            }
        }
    }
}
