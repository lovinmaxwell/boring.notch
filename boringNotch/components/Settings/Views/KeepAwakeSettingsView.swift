//
//  KeepAwakeSettingsView.swift
//  boringNotch
//
//  Keep Awake settings from PR 1311, moved out of the old single-file SettingsView.
//

import Defaults
import SwiftUI

struct KeepAwake: View {
    @Default(.caffeineEnabled) var caffeineEnabled
    @Default(.caffeineLowBatteryCutoff) var caffeineThreshold
    @Default(.caffeineSafetyTimeout) var caffeineTimeout

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .caffeineEnabled) {
                    Text("Enable Keep Awake")
                }
                .settingsSearchAnchor(SearchKey.enableKeepAwake)
                .onChange(of: caffeineEnabled) { _, newValue in
                    if !newValue {
                        CaffeineManager.shared.deactivate()
                    }
                }
            } header: {
                Text("Keep Awake")
            } footer: {
                Text("Shows a cup icon in the notch. Tap it to prevent the display from sleeping.")
            }
            if caffeineEnabled {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Low battery cutoff")
                            Spacer()
                            Text("\(caffeineThreshold)%")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(
                            value: Binding(
                                get: { Double(caffeineThreshold) },
                                set: { caffeineThreshold = Int($0) }
                            ),
                            in: 5...50,
                            step: 5
                        )
                    }
                } header: {
                    Text("Battery Safety")
                } footer: {
                    Text("Auto-disables when on battery and charge drops to this level.")
                }
                Section {
                    Picker("Auto-disable after", selection: $caffeineTimeout) {
                        ForEach(CaffeineTimeoutOption.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                } header: {
                    Text("Safety Timeout")
                } footer: {
                    Text("Automatically disables Keep Awake after the selected duration. Recommended for desktop Macs left unattended.")
                }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Keep Awake")
    }
}

extension KeepAwake {
    enum SearchKey: String, SettingsSearchKey {
        case enableKeepAwake

        static let tab = SettingsTab.keepAwake

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableKeepAwake: .init("Enable Keep Awake", section: "Keep Awake")
            }
        }
    }
}
