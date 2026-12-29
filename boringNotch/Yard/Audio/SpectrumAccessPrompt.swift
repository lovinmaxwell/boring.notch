//
//  SpectrumAccessPrompt.swift
//  Notchyard
//
//  While the player's spectrum is an animation (real-time audio is off), clicking it explains
//  what following the real sound needs and asks for System Audio Recording.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Defaults
import SwiftUI

extension View {
    /// Adds the click-to-allow prompt to a spectrum in the open player.
    func spectrumAccessPrompt() -> some View {
        modifier(SpectrumAccessPromptModifier())
    }
}

private struct SpectrumAccessPromptModifier: ViewModifier {
    @Default(.realtimeAudioWaveform) private var realtimeEnabled
    @EnvironmentObject private var vm: BoringViewModel
    @State private var showPrompt = false
    @State private var phase: SpectrumAccessPromptView.Phase = .explain

    func body(content: Content) -> some View {
        if realtimeEnabled || !AppVolumeMixer.isSupported {
            content
        } else {
            content
                .contentShape(Rectangle())
                .onTapGesture {
                    phase = .explain
                    showPrompt = true
                }
                .help(String(localized: "Click to show the real sound", comment: "Tooltip on the animated spectrum"))
                .popover(isPresented: $showPrompt, arrowEdge: .bottom) {
                    SpectrumAccessPromptView(phase: phase, onAllow: allow, onDismiss: { showPrompt = false })
                        .popoverOutsideClickDismiss(isPresented: $showPrompt)
                }
                .onChange(of: showPrompt) { _, isPresented in
                    vm.isPopoverActive = isPresented
                }
        }
    }

    private func allow() {
        phase = .asking
        Task { @MainActor in
            let granted = await AudioCaptureManager.shared.requestAudioCapturePermission()
            if granted {
                Defaults[.realtimeAudioWaveform] = true
                showPrompt = false
            } else {
                phase = .denied
            }
        }
    }
}

struct SpectrumAccessPromptView: View {
    enum Phase {
        case explain
        case asking
        case denied
    }

    let phase: Phase
    let onAllow: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Live spectrum", comment: "Title of the prompt shown when clicking the animated spectrum")
                    .font(.headline)
            } icon: {
                Image(systemName: "waveform")
            }
            switch phase {
            case .explain, .asking:
                Text("These bars are an animation. To follow the sound that's actually playing, Notchyard needs System Audio Recording access. The playing app's sound is analysed on this Mac only and is never recorded, saved or sent.", comment: "Explanation in the spectrum permission prompt")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(String(localized: "Not Now"), action: onDismiss)
                        .controlSize(.small)
                    Button(String(localized: "Allow…", comment: "Asks macOS for System Audio Recording access"), action: onAllow)
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(phase == .asking)
                }
            case .denied:
                Text("macOS didn't allow it. Turn on Notchyard under Privacy & Security › Screen & System Audio Recording, then click the spectrum again.", comment: "Spectrum permission prompt after access was refused")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(String(localized: "Close"), action: onDismiss)
                        .controlSize(.small)
                    Button(String(localized: "Open System Settings")) {
                        AppVolumePermission.openSystemSettings()
                        onDismiss()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(width: 260)
        .padding(12)
    }
}
