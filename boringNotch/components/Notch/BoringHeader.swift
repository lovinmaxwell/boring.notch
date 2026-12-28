//
//  BoringHeader.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Defaults
import SwiftUI

struct BoringHeader: View {
    @ObservedObject private var codex = CodexActivityManager.shared
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var caffeineManager = CaffeineManager.shared
    @StateObject var shelfState = ShelfStateViewModel.shared

    @ObservedObject var musicManager = MusicManager.shared
    var albumArtNamespace: Namespace.ID? = nil

    /// The tab bar is pointless with a single tab, so it stays hidden then.
    /// The shelf still governs its own tab's visibility: an enabled but empty
    /// shelf keeps the old "only when it has content" behaviour, unless another
    /// opt-in tab (the Pomodoro timer) needs the bar.
    private var shouldShowTabSelection: Bool {
        let enabled = NotchViews.enabledViews
        guard enabled.count > 1 else { return false }
        if Defaults[.boringShelf] {
            // Opt-in tabs (timer, clipboard, stats, ...) need the bar even with an empty shelf.
            let hasOptInTab = enabled.contains { ![.music, .calendar, .shelf].contains($0) }
            return !shelfState.isEmpty || coordinator.alwaysShowTabs || hasOptInTab
        }
        return true
    }

    private var caffeineCapsule: some View {
        Capsule()
            .fill(Color.black)
            .frame(width: 30, height: 30)
            .overlay {
                Image(systemName: caffeineManager.isActive ? "cup.and.heat.waves.fill" : "cup.and.heat.waves")
                    .foregroundColor(caffeineManager.isActive ? Color.effectiveAccent : .white)
                    .padding()
                    .imageScale(.medium)
            }
            .animation(.easeInOut(duration: 0.2), value: caffeineManager.isActive)
    }

    private var caffeineHelpText: String {
        if let endDate = caffeineManager.endDate {
            return String(localized: "Keep Awake: on until \(endDate.formatted(date: .omitted, time: .shortened))")
        }
        return String(localized: "Keep Awake: on")
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left: tab selector
            HStack {
                if shouldShowTabSelection {
                    TabSelectionView()
                } else if vm.notchState == .open {
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)

            if vm.notchState == .open {
                Rectangle()
                    .fill(NSScreen.screen(withUUID: coordinator.selectedScreenUUID)?.safeAreaInsets.top ?? 0 > 0 ? .black : .clear)
                    .frame(width: vm.closedNotchSize.width)
                    .mask {
                        NotchShape()
                    }
            }

            // Right: camera · caffeine · settings · battery
            HStack(spacing: 4) {
                if vm.notchState == .open {
                    if isOSDType(coordinator.sneakPeekState(for: vm.screenUUID).type) && coordinator.shouldShowSneakPeek(on: vm.screenUUID) && Defaults[.showOpenNotchOSD] {
                        OpenNotchOSD(
                             type: coordinator.binding(for: vm.screenUUID).type,
                             value: coordinator.binding(for: vm.screenUUID).value,
                             icon: coordinator.binding(for: vm.screenUUID).icon,
                             accent: coordinator.binding(for: vm.screenUUID).accent
                        )
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    } else {
                        if codex.canShowDetails {
                            Button {
                                let wasShowing = coordinator.currentView == .music && codex.isShowingDetails
                                coordinator.currentView = .music
                                codex.isShowingDetails = !wasShowing
                            } label: {
                                Image(systemName: codex.isShowingDetails ? "music.note" : "terminal")
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .help(codex.isShowingDetails ? "Music" : "Codex conversations")
                        }
                        if musicManager.isPlaying {
                            MusicVisualizer(
                                isPlaying: musicManager.isPlaying,
                                tintColor: Defaults[.coloredSpectrogram]
                                    ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.5)
                                    : Color.gray
                            )
                            .frame(width: 18, height: 12)
                            .conditionalModifier(albumArtNamespace != nil) { view in
                                view.matchedGeometryEffect(id: "spectrum", in: albumArtNamespace!)
                            }
                            .frame(width: 24, height: 24, alignment: .center)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                        }
                        if Defaults[.enableScreenRecordingDetection] && Defaults[.showRecordingIndicator] {
                            RecordingIndicator()
                        }
                        if Defaults[.showMirror] && coordinator.currentView == .music {
                            Button(action: {
                                vm.toggleCameraPreview()
                            }) {
                                Capsule()
                                    .fill(.clear)
                                    .frame(width: 30, height: 30)
                                    .notchGlassControl(in: Capsule(), fallback: .black)
                                    .overlay {
                                        Image(systemName: "web.camera")
                                            .foregroundColor(.white)
                                            .padding()
                                            .imageScale(.medium)
                                    }
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                        if Defaults[.showMicrophoneButtonInNotch] {
                            MicrophoneButton()
                        }

                        // Caffeine toggle — stays in place, filled icon + accent foreground when active
                        if Defaults[.caffeineEnabled] {
                            if caffeineManager.isActive {
                                Button(action: { caffeineManager.deactivate() }) {
                                    caffeineCapsule
                                }
                                .buttonStyle(PlainButtonStyle())
                                .help(caffeineHelpText)
                            } else {
                                // Duration menu from PR 1245; "Until turned off" still honours the safety timeout.
                                Menu {
                                    Button("5 minutes") { caffeineManager.activate(for: 5 * 60) }
                                    Button("15 minutes") { caffeineManager.activate(for: 15 * 60) }
                                    Button("30 minutes") { caffeineManager.activate(for: 30 * 60) }
                                    Button("1 hour") { caffeineManager.activate(for: 60 * 60) }
                                    Button("2 hours") { caffeineManager.activate(for: 2 * 60 * 60) }
                                    Divider()
                                    Button("Until turned off") { caffeineManager.activate() }
                                } label: {
                                    caffeineCapsule
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .frame(width: 30, height: 30)
                                .help("Keep Awake: off")
                            }
                        }

                        if Defaults[.settingsIconInNotch] {
                            Button(action: {
                                vm.close()
                                    SettingsWindowController.shared.showWindow()
                            }) {
                                Capsule()
                                    .fill(.clear)
                                    .frame(width: 30, height: 30)
                                    .notchGlassControl(in: Capsule(), fallback: .black)
                                    .overlay {
                                        Image(systemName: "gear")
                                            .foregroundColor(.white)
                                            .padding()
                                            .imageScale(.medium)
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainButtonStyle())
                        }

                        if Defaults[.showBatteryIndicator] {
                            BoringBatteryView(
                                batteryWidth: 30,
                                isCharging: batteryModel.isCharging,
                                isInLowPowerMode: batteryModel.isInLowPowerMode,
                                isPluggedIn: batteryModel.isPluggedIn,
                                levelBattery: batteryModel.levelBattery,
                                maxCapacity: batteryModel.maxCapacity,
                                timeToFullCharge: batteryModel.timeToFullCharge,
                                timeToDischarge: batteryModel.timeToDischarge,
                                maxAdapterWatts: batteryModel.maxAdapterWatts,
                                isForNotification: false
                            )
                        }
                    }
                }
            }
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .animation(.smooth(duration: 0.25), value: musicManager.isPlaying)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)
        }
        .foregroundColor(.gray)
        .environmentObject(vm)
    }

    func isOSDType(_ type: SneakContentType) -> Bool {
        switch type {
        case .volume, .brightness, .backlight, .mic:
            return true
        default:
            return false
        }
    }
}

/// Mutes the microphone; right-click to pick the input device.
private struct MicrophoneButton: View {
    @ObservedObject private var microphone = MicrophoneManager.shared

    var body: some View {
        Button {
            microphone.toggleMute()
        } label: {
            Capsule()
                .fill(.black)
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: "mic")
                        .symbolVariant(microphone.isMuted ? .slash : .none)
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(microphone.isMuted ? Color.red : Color.white)
                        .padding()
                        .imageScale(.medium)
                        .animation(.smooth(duration: 0.25), value: microphone.isMuted)
                }
        }
        .buttonStyle(PlainButtonStyle())
        .contextMenu {
            if microphone.devices.isEmpty {
                Button("No Input Devices Available") {}
                    .disabled(true)
            } else {
                Picker("Input", selection: Binding(
                    get: { microphone.activeDeviceID },
                    set: { microphone.selectInputDevice($0) }
                )) {
                    ForEach(microphone.devices) { device in
                        Text(device.name).tag(device.id)
                    }
                }
                .pickerStyle(.inline)
            }

            Divider()

            Button("Sound Settings…") {
                microphone.openSoundSettings()
            }
        }
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel(camera: CameraModel()))
}
