//
//  AppVolumeMixerView.swift
//  Notchyard
//
//  The per-app volume panel (opened from the player's controls) and its widget.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Defaults
import SwiftUI

/// The panel's content: one row per app playing sound.
struct AppVolumeMixerPanel: View {
    @ObservedObject private var mixer = AppVolumeMixer.shared
    @Default(.appVolumeMixerEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("App Volume", comment: "Title of the per-app volume panel")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if mixer.rows.contains(where: { !$0.setting.isPassthrough }) {
                    Button {
                        mixer.resetAll()
                    } label: {
                        Text("Reset All", comment: "Puts every app back to its own volume")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.75))
                }
            }
            AppVolumeMixerList(rows: mixer.rows, notice: mixer.notice, isEnabled: isEnabled, compact: false)
        }
        .frame(width: 290)
        .padding(12)
        .background(AppVolumeMixerStyle.background)
        .colorScheme(.dark)
        .onAppear { mixer.beginViewing() }
        .onDisappear { mixer.endViewing() }
    }
}

enum AppVolumeMixerStyle {
    static let background = Color(white: 0.11)
    static let listMaxHeight: CGFloat = 240
}

/// The rows, the notice and the empty states. Shared by the panel and the widget.
struct AppVolumeMixerList: View {
    let rows: [AppVolumeRow]
    let notice: AppVolumeMixer.Notice?
    let isEnabled: Bool
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            if !isEnabled {
                hint(String(localized: "Turn on App Volume in Settings › Media.", comment: "Per-app volume panel when the feature is off"))
            } else {
                if let notice, !compact {
                    noticeView(notice)
                }
                if rows.isEmpty {
                    hint(String(localized: "No apps are playing sound.", comment: "Per-app volume panel with nothing playing"))
                } else if compact {
                    ForEach(rows.prefix(3)) { row in
                        AppVolumeMixerRowView(row: row, compact: true)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(rows) { row in
                                AppVolumeMixerRowView(row: row, compact: false)
                            }
                        }
                    }
                    .frame(maxHeight: AppVolumeMixerStyle.listMaxHeight)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(compact ? .system(size: 10) : .caption)
            .foregroundStyle(.white.opacity(0.65))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func noticeView(_ notice: AppVolumeMixer.Notice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch notice {
            case .noSoundCaptured:
                Label {
                    Text("No sound came through, so every app was put back to its own volume. Allow Notchyard under Privacy & Security › Screen & System Audio Recording, then try again.", comment: "Per-app volume notice when the captured sound is silent")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Button {
                    AppVolumePermission.openSystemSettings()
                } label: {
                    Text("Open System Settings")
                }
                .controlSize(.small)
            case .couldNotAdjust(let name):
                Label {
                    Text("\(name) could not be adjusted and plays at its own volume.", comment: "Per-app volume notice; the placeholder is an app name")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.8))
        .fixedSize(horizontal: false, vertical: true)
        .onTapGesture { AppVolumeMixer.shared.dismissNotice() }
    }
}

struct AppVolumeMixerRowView: View {
    let row: AppVolumeRow
    let compact: Bool

    var body: some View {
        HStack(spacing: compact ? 5 : 8) {
            AppVolumeIcon(path: row.source.iconPath)
                .frame(width: compact ? 16 : 22, height: compact ? 16 : 22)
                .help(row.source.name)
            if !compact {
                Text(row.source.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(width: 92, alignment: .leading)
            }
            Slider(value: levelBinding, in: 0...1)
                .controlSize(.mini)
                .tint(.white)
                .disabled(!row.isAdjustable)
                .accessibilityLabel(Text("\(row.source.name) volume", comment: "Accessibility label of a per-app volume slider"))
            if !compact {
                Text(percentText)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 32, alignment: .trailing)
            }
            Button {
                AppVolumeMixer.shared.toggleMute(for: row.id)
            } label: {
                Image(systemName: row.setting.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: compact ? 10 : 11))
                    .foregroundStyle(row.setting.isMuted ? .orange : .white.opacity(0.8))
                    .frame(width: compact ? 16 : 20, height: compact ? 16 : 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!row.isAdjustable)
            .accessibilityLabel(row.setting.isMuted
                ? Text("Unmute \(row.source.name)", comment: "Per-app volume mute button")
                : Text("Mute \(row.source.name)", comment: "Per-app volume mute button"))
        }
        .opacity(row.isAdjustable ? 1 : 0.5)
        .help(row.isAdjustable ? "" : String(localized: "This app plays on another output device and can't be adjusted here.", comment: "Per-app volume tooltip"))
    }

    private var levelBinding: Binding<Double> {
        Binding(
            get: { row.setting.isMuted ? 0 : row.setting.level },
            set: { AppVolumeMixer.shared.setLevel($0, for: row.id) }
        )
    }

    private var percentText: String {
        if row.setting.isMuted { return String(localized: "Muted", comment: "Per-app volume value when muted") }
        return "\(Int((row.setting.level * 100).rounded()))%"
    }
}

private struct AppVolumeIcon: View {
    let path: String?
    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "app.fill").resizable().aspectRatio(contentMode: .fit).foregroundStyle(.white.opacity(0.5))
        }
    }

    private var image: NSImage? {
        guard let path else { return nil }
        if let cached = Self.cache.object(forKey: path as NSString) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        Self.cache.setObject(icon, forKey: path as NSString)
        return icon
    }
}

/// The App Volume control in the player's control row.
struct AppVolumeControlButton: View {
    @EnvironmentObject var vm: BoringViewModel
    @State private var showPanel = false

    var body: some View {
        HoverButton(icon: "slider.horizontal.3", isActive: showPanel) {
            showPanel.toggle()
        }
        .popover(isPresented: $showPanel, arrowEdge: .bottom) {
            AppVolumeMixerPanel()
                .presentationBackground(AppVolumeMixerStyle.background)
                .popoverOutsideClickDismiss(isPresented: $showPanel)
        }
        .onChange(of: showPanel) { _, isPresented in
            vm.isPopoverActive = isPresented
        }
        .onDisappear {
            if showPanel { vm.isPopoverActive = false }
        }
    }
}

/// The App Volume widget: the first three apps, icon, slider and mute.
struct AppVolumeWidget: View {
    @ObservedObject private var mixer = AppVolumeMixer.shared

    var body: some View {
        WidgetTileLayout(symbol: NotchWidgetKind.appVolume.symbol, title: NotchWidgetKind.appVolume.title) {
            AppVolumeMixerList(rows: mixer.rows, notice: mixer.notice, isEnabled: true, compact: true)
        }
        .onAppear { mixer.beginViewing() }
        .onDisappear { mixer.endViewing() }
    }
}

enum AppVolumePermission {
    static func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }
}
