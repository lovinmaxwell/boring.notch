//
//  BatteryInfoPageView.swift
//  boringNotch
//
//  Battery tab: the Mac battery next to connected AirPods (left, right, charging case)
//  and other Bluetooth accessories. Accessory levels come from BluetoothAccessoryManager.
//

import SwiftUI
import Defaults
import AppKit

enum BatterySymbolHelper {
    static func symbol(_ candidates: [String], fallback: String = "questionmark.circle") -> String {
        for name in candidates where NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            return name
        }
        if NSImage(systemSymbolName: fallback, accessibilityDescription: nil) != nil {
            return fallback
        }
        return "questionmark.circle"
    }

    static func leftSymbol(for deviceName: String) -> String {
        if deviceName.lowercased().contains("pro") {
            return symbol(["airpodpro.left", "airpod.left"], fallback: "l.circle")
        }
        return symbol(["airpod.left", "airpodpro.left"], fallback: "l.circle")
    }

    static func rightSymbol(for deviceName: String) -> String {
        if deviceName.lowercased().contains("pro") {
            return symbol(["airpodpro.right", "airpod.right"], fallback: "r.circle")
        }
        return symbol(["airpod.right", "airpodpro.right"], fallback: "r.circle")
    }

    static func caseSymbol() -> String {
        symbol(
            [
                "airpodspro.chargingcase.wireless.fill",
                "airpodspro.chargingcase.wireless",
                "airpods.chargingcase.wireless.fill",
                "airpods.chargingcase.wireless",
                "earbuds.case.fill",
                "earbuds.case"
            ],
            fallback: "battery.0"
        )
    }

    static func batteryLevelSymbol(level: Int) -> String {
        switch level {
        case ..<13: return symbol(["battery.0percent", "battery.0"], fallback: "battery.0")
        case ..<38: return symbol(["battery.25percent", "battery.25"], fallback: "battery.0")
        case ..<63: return symbol(["battery.50percent", "battery.50"], fallback: "battery.0")
        case ..<88: return symbol(["battery.75percent", "battery.75"], fallback: "battery.0")
        default: return symbol(["battery.100percent", "battery.100"], fallback: "battery.100")
        }
    }
}

struct BatteryInfoPageView: View {
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @Environment(\.openURL) private var openURL
    @State private var accessories: [ConnectedAccessory] = []

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            macBatteryColumn
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider()
                .background(Color.white.opacity(0.2))

            accessoriesColumn
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            // Accessory batteries have no change notification; poll while the page is visible.
            while !Task.isCancelled {
                let latest = BluetoothAccessoryManager.connectedAccessories()
                if latest != accessories {
                    withAnimation(.smooth) { accessories = latest }
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private var macBatteryColumn: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: BatterySymbolHelper.batteryLevelSymbol(level: Int(batteryModel.levelBattery)))
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(macBatteryColor)
                Text("Mac")
                    .font(.headline)
                    .fontWeight(.semibold)
                Spacer(minLength: 4)
                if Defaults[.showBatteryPercentage] {
                    Text("\(Int(batteryModel.levelBattery))%")
                        .font(.headline)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
            }

            if let maxCapacity = batteryModel.maxCapacity {
                compactRow("Maximum capacity \(Int(maxCapacity))%", systemImage: "gauge.with.dots.needle.50percent")
            }
            if batteryModel.isInLowPowerMode {
                compactRow("Low Power Mode", systemImage: "bolt.circle", tint: .yellow)
            }
            if batteryModel.isCharging {
                compactRow("Charging", systemImage: "bolt.fill", tint: .green)
            } else if batteryModel.isPluggedIn {
                compactRow("Plugged In", systemImage: "powerplug.fill")
            }
            if batteryModel.timeToFullCharge > 0 {
                compactRow("\(batteryModel.timeToFullCharge) min to full", systemImage: "clock")
            }

            Button(action: openBatteryPreferences) {
                Label("Battery Settings", systemImage: "gearshape")
                    .font(.subheadline)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .foregroundStyle(.white)
    }

    private var accessoriesColumn: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: BatterySymbolHelper.symbol(["airpodspro", "airpods"], fallback: "headphones"))
                    .font(.system(size: 18, weight: .medium))
                Text("Accessories")
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            .foregroundStyle(.white)

            if accessories.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 14))
                    Text("No connected AirPods or accessories with battery information")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.secondary)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(accessories) { accessory in
                            AccessoryBatteryRow(accessory: accessory)
                        }
                    }
                }
            }
        }
    }

    private func compactRow(_ title: LocalizedStringKey, systemImage: String, tint: Color = .white.opacity(0.85)) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 12))
                .frame(width: 15)
                .foregroundStyle(tint)
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .font(.subheadline)
    }

    private var macBatteryColor: Color {
        if batteryModel.isInLowPowerMode { return .yellow }
        if batteryModel.levelBattery <= 20 && !batteryModel.isCharging && !batteryModel.isPluggedIn { return .red }
        if batteryModel.isCharging || batteryModel.isPluggedIn || batteryModel.levelBattery >= 100 { return .green }
        return .white
    }

    private func openBatteryPreferences() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.battery") {
            openURL(url)
        }
    }
}

private struct AccessoryBatteryRow: View {
    let accessory: ConnectedAccessory

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: accessory.icon)
                    .font(.system(size: 14, weight: .medium))
                Text(accessory.name)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(.white)

            HStack(alignment: .top, spacing: 12) {
                if let left = accessory.battery.left {
                    batteryCell(icon: BatterySymbolHelper.leftSymbol(for: accessory.name), label: "L", percent: left)
                }
                if let right = accessory.battery.right {
                    batteryCell(icon: BatterySymbolHelper.rightSymbol(for: accessory.name), label: "R", percent: right)
                }
                if let caseLevel = accessory.battery.caseLevel {
                    batteryCell(icon: BatterySymbolHelper.caseSymbol(), label: "Case", percent: caseLevel)
                }
                if let single = accessory.battery.single {
                    batteryCell(icon: BatterySymbolHelper.batteryLevelSymbol(level: single), label: "Battery", percent: single)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func batteryCell(icon: String, label: LocalizedStringKey, percent: Int) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .frame(width: 20, height: 17)
                .foregroundStyle(percent <= 20 ? .red : .white.opacity(0.9))
            Text("\(percent)%")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 42)
        .foregroundStyle(.white.opacity(0.9))
    }
}
