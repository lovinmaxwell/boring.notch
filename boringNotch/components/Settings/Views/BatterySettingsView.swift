//
//  BatterySettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Defaults
import SwiftUI

struct BatterySettingsView: View {
    @Default(.showPowerStatusNotifications) private var showPowerStatusNotifications
    @Default(.batteryLowAlert) private var batteryLowAlert
    @Default(.batteryGradedColors) private var batteryGradedColors
    @Default(.batteryLowThreshold) private var batteryLowThreshold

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
                Group {
                    Defaults.Toggle(key: .batteryFullAlert) {
                        Text("Notify when fully charged")
                    }
                    .settingsSearchAnchor(SearchKey.fullAlert)
                    Defaults.Toggle(key: .batteryLowAlert) {
                        Text("Notify when the battery is low")
                    }
                    .settingsSearchAnchor(SearchKey.lowAlert)
                }
                .disabled(!showPowerStatusNotifications)
                Defaults.Toggle(key: .batteryGradedColors) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Colour the battery by charge")
                        Text("Yellow from ten points above the low-battery level, red at it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsSearchAnchor(SearchKey.gradedColors)
                if batteryLowAlert || batteryGradedColors {
                    Stepper(value: $batteryLowThreshold, in: BatteryAlertTracker.thresholdRange, step: 5) {
                        HStack {
                            Text("Low battery level")
                            Spacer()
                            Text(Double(batteryLowThreshold) / 100, format: .percent.precision(.fractionLength(0)))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .settingsSearchAnchor(SearchKey.lowThreshold)
                }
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
        case fullAlert
        case lowAlert
        case gradedColors
        case lowThreshold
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
            case .fullAlert: .init("Notify when fully charged", section: "General")
            case .lowAlert: .init("Notify when the battery is low", section: "General")
            case .gradedColors: .init("Colour the battery by charge", section: "General", keywords: ["yellow", "red"])
            case .lowThreshold: .init("Low battery level", section: "General")
            case .percentage: .init("Show battery percentage", section: "Battery Information")
            case .powerStatusIcons: .init("Show power status icons", section: "Battery Information")
            case .chargingWattage: .init("Show charging wattage", section: "Battery Information")
            case .bluetoothAccessories: .init("Show Bluetooth accessory connections", section: "Accessories")
            case .batteryPage: .init("Show battery page", section: "Accessories", keywords: ["AirPods", "charging case"])
            }
        }
    }
}
