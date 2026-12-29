//
//  ColourReaderSettings.swift
//  Notchyard
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Settings for the colour reader: whether it is on, its shortcut, the flashing light
//  notice, and the white paper calibration saved for each Mac.
//

import CryptoKit
import Defaults
import IOKit
import KeyboardShortcuts
import SwiftUI

/// White paper as this Mac's sensor read it.
struct ColourReaderWhite: Codable, Equatable, Defaults.Serializable {
    var x: Double
    var y: Double
    var z: Double
    var date: Date

    var xyz: ColourXYZ { ColourXYZ(x: x, y: y, z: z) }
}

extension Defaults.Keys {
    /// The colour reader in the Capture tab. Off by default: it flashes the screen and reads
    /// the light sensor through private macOS calls.
    static let colourReaderEnabled = Key<Bool>("colourReaderEnabled", default: false)
    /// The flashing light notice was read and accepted.
    static let colourReaderFlashNoticeAccepted = Key<Bool>("colourReaderFlashNoticeAccepted", default: false)
    /// White paper calibrations by Mac (see `ColourReaderCalibration.macKey`).
    static let colourReaderWhites = Key<[String: ColourReaderWhite]>("colourReaderWhites", default: [:])
    /// The built-in display's brightness before a session raised it; set until it is put back,
    /// so a crash mid-session is repaired at the next launch.
    static let colourReaderBrightnessToRestore = Key<Double?>("colourReaderBrightnessToRestore", default: nil)
}

extension KeyboardShortcuts.Name {
    /// No default: the user records one in Settings.
    static let openColourReader = Self("openColourReader")
}

enum ColourReaderCalibration {
    /// This Mac: its model and a hash of its hardware UUID, so a calibration moved to another
    /// Mac with the preferences is not used there.
    static let macKey: String = {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let modelName = String(cString: model)

        var uuid = ""
        let expert = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        if expert != 0 {
            if let value = IORegistryEntryCreateCFProperty(expert, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String {
                uuid = value
            }
            IOObjectRelease(expert)
        }
        let digest = SHA256.hash(data: Data(uuid.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return "\(modelName)-\(digest)"
    }()

    static var modelName: String { String(macKey.split(separator: "-").first ?? "") }

    static var saved: ColourReaderWhite? { Defaults[.colourReaderWhites][macKey] }

    /// The reference white for readings: this Mac's own, or the one nocamera shipped with.
    static var white: ColourXYZ { saved?.xyz ?? ColourReaderMath.defaultWhite }

    static func save(_ white: ColourXYZ) {
        Defaults[.colourReaderWhites][macKey] = ColourReaderWhite(x: white.x, y: white.y, z: white.z, date: Date())
    }

    static func reset() {
        Defaults[.colourReaderWhites][macKey] = nil
    }
}

/// The colour reader's part of Settings > Capture.
struct ColourReaderSettingsSection: View {
    let captureEnabled: Bool

    @Default(.colourReaderEnabled) private var enabled
    @Default(.colourReaderWhites) private var whites
    /// nil until checked; `.some(nil)` when the sensor can be read.
    @State private var support: ColourReaderUnavailable??

    var body: some View {
        Section {
            Defaults.Toggle(key: .colourReaderEnabled) {
                Text("Read the colour of things held to the screen")
            }
            .disabled(isUnsupported)
            .settingsSearchAnchor(CaptureSettingsView.SearchKey.colourReader)

            if let reason = support ?? nil, reason != .noBuiltInDisplay {
                Label(ColourReaderText.unavailable(reason).title, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("White calibration")
                    Text(calibrationStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if whites[ColourReaderCalibration.macKey] != nil {
                    Button("Reset") { ColourReaderCalibration.reset() }
                }
                Button("Calibrate…") { ColourReaderController.shared.open(mode: .calibrate) }
            }
            .disabled(!enabled || isUnsupported)

            KeyboardShortcuts.Recorder("Open the colour reader:", name: .openColourReader)
                .disabled(!enabled || isUnsupported)
                .settingsSearchAnchor(CaptureSettingsView.SearchKey.colourReaderShortcut)

            Button("Show your colours") { YourColoursWindow.show() }
        } header: {
            Text("Colour reader (camera off)")
        } footer: {
            Text(
                """
                Hold something flat against the screen just under the camera. The screen lights it \
                white, goes black for a moment to measure the room and lights it again, while the \
                True Tone light sensor beside the camera measures what bounces back. The camera \
                stays off and nothing leaves your Mac. Readings are estimates: the method was \
                calibrated on one MacBook Pro (M5 Max), so calibrate it with plain white paper on \
                this Mac. It reads the sensor through private macOS calls, so a macOS update could \
                stop it working. The screen flashes white and black while it measures; do not use \
                it if flashing light affects you.
                """
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .disabled(!captureEnabled)
        .onAppear {
            if support == nil { support = .some(HIDAmbientLightSensor.probe()) }
        }
    }

    private var isUnsupported: Bool {
        guard let reason = support ?? nil else { return false }
        return reason != .noBuiltInDisplay
    }

    private var calibrationStatus: String {
        guard let white = whites[ColourReaderCalibration.macKey] else {
            return String(localized: "Not calibrated on this Mac (\(ColourReaderCalibration.modelName)). Colours may read a little warm or cool.")
        }
        return String(localized: "Calibrated on this Mac on \(white.date.formatted(date: .abbreviated, time: .omitted)).")
    }
}
