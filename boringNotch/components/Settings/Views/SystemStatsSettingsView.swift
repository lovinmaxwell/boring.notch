//
//  SystemStatsSettingsView.swift
//  boringNotch
//

import Defaults
import SwiftUI

struct SystemStatsSettingsView: View {
    @Default(.systemStatsEnabled) private var systemStatsEnabled

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .systemStatsEnabled) {
                    Text("Show Stats tab")
                }
                .settingsSearchAnchor(SearchKey.showStats)
            } header: {
                Text("General")
            } footer: {
                Text("Adds a tab with CPU and memory usage. Stats update every half second while the notch is open, and stop as soon as it closes.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .systemStatsShowGPU) {
                    Text("GPU usage")
                }
                .settingsSearchAnchor(SearchKey.gpuUsage)
                Defaults.Toggle(key: .systemStatsShowCPUTemperature) {
                    Text("CPU temperature")
                }
                .settingsSearchAnchor(SearchKey.cpuTemperature)
            } header: {
                Text("Extra gauges")
            } footer: {
                Text("Read by the Boring Notch helper every two seconds while the notch is open. A gauge shows – when this Mac doesn't report the value.")
                    .foregroundStyle(.secondary)
            }
            .disabled(!systemStatsEnabled)
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .navigationTitle("System Stats")
    }
}

extension SystemStatsSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case showStats
        case gpuUsage
        case cpuTemperature

        static let tab = SettingsTab.stats

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showStats: .init("Show Stats tab", section: "General")
            case .gpuUsage: .init("GPU usage", section: "Extra gauges", keywords: ["graphics"])
            case .cpuTemperature: .init("CPU temperature", section: "Extra gauges", keywords: ["thermal", "heat", "SMC"])
            }
        }
    }
}
