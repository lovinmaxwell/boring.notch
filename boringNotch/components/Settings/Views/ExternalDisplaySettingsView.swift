//
//  ExternalDisplaySettingsView.swift
//  boringNotch
//
//  Hardware brightness of external displays, set over DDC/CI by the XPC helper.
//

import Defaults
import SwiftUI

struct ExternalDisplaySettings: View {
    @Default(.showDisplayTab) private var showDisplayTab
    @Default(.showHomeBrightnessSlider) private var showHomeBrightnessSlider

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showDisplayTab) {
                    Text("Show Display tab")
                }
                .settingsSearchAnchor(SearchKey.showDisplayTab)
                Defaults.Toggle(key: .showHomeBrightnessSlider) {
                    Text("Show brightness slider on Home")
                }
                .settingsSearchAnchor(SearchKey.showHomeBrightnessSlider)
            } header: {
                Text("External display brightness")
            } footer: {
                Text("Sets the brightness of the monitor itself over DDC/CI. The Home slider appears while a display that supports it is connected.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            // Only asks the displays once the feature is on.
            if showDisplayTab || showHomeBrightnessSlider {
                ConnectedDisplaysSection()
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("External Display")
    }
}

private struct ConnectedDisplaysSection: View {
    @ObservedObject private var manager = ExternalDisplayManager.shared

    var body: some View {
        Section {
            if manager.displays.isEmpty {
                Text("No supported display connected. Some monitors need DDC/CI turned on in their own menu.")
                    .foregroundStyle(.secondary)
            }
            ForEach(manager.displays) { display in
                LabeledContent(display.name, value: "\(Int((display.brightness * 100).rounded()))%")
            }
        } header: {
            Text("Connected displays")
        }
        .onAppear { manager.refresh() }
    }
}

extension ExternalDisplaySettings {
    enum SearchKey: String, SettingsSearchKey {
        case showDisplayTab
        case showHomeBrightnessSlider

        static let tab = SettingsTab.externalDisplay

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showDisplayTab: .init(
                "Show Display tab", section: "External display brightness",
                keywords: ["Brightness", "Monitor", "DDC"])
            case .showHomeBrightnessSlider: .init(
                "Show brightness slider on Home", section: "External display brightness",
                keywords: ["Brightness", "Monitor", "DDC"])
            }
        }
    }
}
