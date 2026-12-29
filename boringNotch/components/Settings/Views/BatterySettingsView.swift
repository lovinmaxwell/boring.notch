//
//  BatterySettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Defaults
import SwiftUI

struct BatterySettingsView: View {
    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showBatteryIndicator) {
                    Text("Show battery indicator")
                }
                .settingsSearchAnchor(SearchKey.indicator)
                Defaults.Toggle(key: .showPowerStatusNotifications) {
                    Text("Show power status notifications")
                }
                .settingsSearchAnchor(SearchKey.powerStatusNotifications)
            } header: {
                Text("General")
            }
            Section {
                Defaults.Toggle(key: .showBatteryPercentage) {
                    Text("Show battery percentage")
                }
                .settingsSearchAnchor(SearchKey.percentage)
                Defaults.Toggle(key: .showPowerStatusIcons) {
                    Text("Show power status icons")
                }
                .settingsSearchAnchor(SearchKey.powerStatusIcons)
                Defaults.Toggle(key: .showChargingWattage) {
                    Text("Show charging wattage")
                }
                .settingsSearchAnchor(SearchKey.chargingWattage)
            } header: {
                Text("Battery Information")
            }
            Section {
                Defaults.Toggle(key: .showBluetoothAccessories) {
                    Text("Show Bluetooth accessory connections")
                }
                .settingsSearchAnchor(SearchKey.bluetoothAccessories)
                Defaults.Toggle(key: .showBatteryPage) {
                    Text("Show battery page")
                }
                .settingsSearchAnchor(SearchKey.batteryPage)
            } header: {
                Text("Accessories")
            } footer: {
                Text(
                    "Shows AirPods, headphones, keyboards and mice in the notch when they connect, with their battery level when available. The battery page adds a tab with your Mac's battery next to connected AirPods (left, right and charging case) and other accessories. macOS will ask for Bluetooth access.",
                    comment: "Footer for the Bluetooth accessory connection setting."
                )
                .foregroundStyle(.secondary)
                .font(.caption)
            }
        }
        .onAppear {
            Task { @MainActor in
                await XPCHelperClient.shared.isAccessibilityAuthorized()
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Battery")
    }
}

extension BatterySettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case indicator
        case powerStatusNotifications
        case percentage
        case powerStatusIcons
        case chargingWattage
        case bluetoothAccessories
        case batteryPage

        static let tab = SettingsTab.battery

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .indicator: .init("Show battery indicator", section: "General")
            case .powerStatusNotifications: .init("Show power status notifications", section: "General")
            case .percentage: .init("Show battery percentage", section: "Battery Information")
            case .powerStatusIcons: .init("Show power status icons", section: "Battery Information")
            case .chargingWattage: .init("Show charging wattage", section: "Battery Information")
            case .bluetoothAccessories: .init("Show Bluetooth accessory connections", section: "Accessories")
            case .batteryPage: .init("Show battery page", section: "Accessories", keywords: ["AirPods", "charging case"])
            }
        }
    }
}
