//
//  TerminalSettingsView.swift
//  Notchyard
//
//  Settings for the Terminal workspace.
//

import Defaults
import SwiftUI

struct TerminalSettingsView: View {
    @Default(.showTerminalTab) private var enabled
    @Default(.terminalFontSize) private var fontSize

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showTerminalTab) {
                    Text("Terminal workspace")
                }
                .settingsSearchAnchor(SearchKey.showTerminalTab)
            } header: {
                Text("Terminal")
            } footer: {
                Text("Runs your login shell in your home folder, inside the notch. Notchyard's helper starts the shell outside the app sandbox, so the shell and everything you run in it have your full user rights, as in Terminal. The shell keeps running while you switch workspaces and is closed when you turn this off or quit Notchyard. Nothing you type or see is stored or sent anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Stepper(value: $fontSize, in: 9...16, step: 1) {
                    HStack {
                        Text("Font size")
                        Spacer()
                        Text("\(Int(fontSize)) pt")
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsSearchAnchor(SearchKey.fontSize)

                Defaults.Toggle(key: .terminalOptionAsMeta) {
                    Text("Use Option as Meta key")
                }
                .settingsSearchAnchor(SearchKey.optionAsMeta)
            } header: {
                Text("Keyboard and text")
            } footer: {
                Text("With Option as Meta, Option plus a key sends Escape and the key (for shell and editor shortcuts) instead of typing your keyboard layout's Option character. Click the terminal to type in it; the notch stays open while you type. Escape at the prompt stops typing (full-screen programs such as vim still get Escape; Option-Escape or Control-[ always send it). ⌘C copies the selection and ⌘V pastes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!enabled)
        }
    }

    enum SearchKey: String, SettingsSearchKey {
        case showTerminalTab
        case fontSize
        case optionAsMeta

        static let tab = SettingsTab.terminal

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showTerminalTab: .init("Terminal workspace", section: "Terminal", keywords: ["Shell", "Command line", "zsh"])
            case .fontSize: .init("Font size", section: "Keyboard and text", keywords: ["Terminal"])
            case .optionAsMeta: .init("Use Option as Meta key", section: "Keyboard and text", keywords: ["Terminal", "Alt"])
            }
        }
    }
}
