//
//  MediaSettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Defaults
import SwiftUI

struct MediaSettingsView: View {
    @Default(.waitInterval) var waitInterval
    @Default(.musicLiveActivityMargin) private var musicLiveActivityMargin
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Default(.hideNotchOption) var hideNotchOption
    @Default(.menuBarCollisionBehavior) var menuBarCollisionBehavior
    @Default(.enableSneakPeek) private var enableSneakPeek
    @Default(.sneakPeekStyles) var sneakPeekStyles
    @Default(.sneakPeekDuration) var sneakPeekDuration
    @Default(.sneakPeekAlwaysVisible) var sneakPeekAlwaysVisible
    @Default(.albumArtDisplayMode) var albumArtDisplayMode
    @Default(.sliderColor) var sliderColor

    @Default(.pearAPIPort) private var pearAPIPort
    @Default(.enableMultipleMediaSources) private var enableMultipleMediaSources
    @Default(.mediaSourcePriority) private var mediaSourcePriority
    @State private var pearPortText = ""

    @Default(.enableLyrics) var enableLyrics
    @Default(.browserTabSwitching) private var browserTabSwitching
    @Default(.showCalendar) private var showCalendar
    @ObservedObject private var musicManager = MusicManager.shared
    @Default(.skipInterval) private var skipInterval
    @State private var isCustomSkipInterval = !MediaSettingsView.presetSkipIntervals.contains(Defaults[.skipInterval])

    private static let presetSkipIntervals = [5, 10, 15, 30]

    private var realtimeAudioWaveformSupported: Bool {
        if #available(macOS 14.2, *) {
            return true
        }
        return false
    }

    @Default(.showMediaProgressBar) private var showMediaProgressBar
    @Default(.mediaProgressBarThickness) private var mediaProgressBarThickness
    @Default(.mediaProgressBarColor) private var mediaProgressBarColor
    @Default(.mediaProgressBarUpdateInterval) private var mediaProgressBarUpdateInterval

    var body: some View {
        Form {
            Section {
                Toggle("Use multiple media sources", isOn: $enableMultipleMediaSources.animation())
                    .settingsSearchAnchor(SearchKey.multipleSources)
                if enableMultipleMediaSources {
                    MediaSourcePriorityView()
                } else {
                    Picker("Music Source", selection: mediaControllerSelection) {
                        ForEach(MediaControllerType.allCases) { controller in
                            Text(controller.localizedResource)
                                .tag(controller)
                                .disabled(
                                    controller == .nowPlaying
                                        && !musicManager.nowPlayingAvailability.isSelectable
                                )
                        }
                    }
                    .settingsSearchAnchor(SearchKey.musicSource)
                }
            } header: {
                Text("Media Source")
            } footer: {
                mediaSourceFooter
            }

            if usesYouTubeMusic {
                Section {
                    TextField("API server port", text: $pearPortText)
                        .onSubmit { applyPearPort() }
                    Button("Apply Port") { applyPearPort() }
                        .disabled(validPearPort == nil || validPearPort == pearAPIPort)
                    if validPearPort == nil {
                        Text("Enter a port from 1 to 65535.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Pear connection")
                } footer: {
                    Text("This source talks only to the Pear desktop client (formerly th-ch/youtube-music). In Pear, enable Plugins → API Server. Enter the same port shown there (default: 26538), then approve Notchyard’s access request in Pear. The connection stays on this Mac. For YouTube Music in a browser, choose Now Playing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .onAppear { pearPortText = String(pearAPIPort) }
            }

            if musicManager.preferredMediaController == .youtubeMusicPWA {
                BrowserBridgeSettingsSection()
            }

            Section {
                Toggle(
                    "Show music live activity",
                    isOn: $coordinator.musicLiveActivityEnabled.animation()
                )
                .settingsSearchAnchor(SearchKey.musicLiveActivity)
                Slider(value: $musicLiveActivityMargin, in: MusicLiveActivityMargin.range, step: 2) {
                    Text("Live activity side margin - \(musicLiveActivityMargin, specifier: "%.0f")")
                }
                .disabled(!coordinator.musicLiveActivityEnabled)
                Defaults.Toggle(key: .showMediaProgressBar) {
                    Text("Show progress bar under notch")
                }
                if showMediaProgressBar {
                    HStack {
                        Text("Progress bar thickness")
                        Spacer()
                        Text("\(mediaProgressBarThickness, specifier: "%.1f") px")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $mediaProgressBarThickness, in: 1 ... 5, step: 0.5)
                    Picker("Progress bar color", selection: $mediaProgressBarColor) {
                        ForEach(SliderColorEnum.allCases, id: \.self) { option in
                            Text(option.localizedString)
                        }
                    }
                    Picker("Progress bar smoothness", selection: $mediaProgressBarUpdateInterval) {
                        Text("Power saver").tag(0.5)
                        Text("Balanced").tag(0.2)
                        Text("Smooth").tag(0.1)
                    }
                }
                Defaults.Toggle(key: .showClosedNotchLyrics) {
                    Text("Show lyrics in closed notch")
                }
                .disabled(!coordinator.musicLiveActivityEnabled)
                Defaults.Toggle(key: .closedNotchQuickControls) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quick controls on the closed notch")
                        Text("Hover the artwork to see the song, click the visualizer to play or pause, without opening the notch.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!coordinator.musicLiveActivityEnabled)
                .settingsSearchAnchor(SearchKey.quickControls)
                Toggle("Show sneak peek on playback changes", isOn: $enableSneakPeek)
                    .settingsSearchAnchor(SearchKey.sneakPeek)
                Picker("Sneak Peek Style", selection: $sneakPeekStyles) {
                    ForEach(SneakPeekStyle.allCases) { style in
                        Text(style.localizedString).tag(style)
                    }
                }
                .settingsSearchAnchor(SearchKey.sneakPeekStyle)
                Defaults.Toggle(key: .sneakPeekInMenuBarWithoutNotch) {
                    Text("Keep sneak peek in the menu bar on displays without a notch")
                }
                .settingsSearchAnchor(SearchKey.sneakPeekInMenuBar)
                Toggle(isOn: $sneakPeekAlwaysVisible.animation()) {
                    Text("Always show sneak peek", comment: "Toggle keeping the song title visible next to the closed notch while music plays.")
                }
                Stepper(value: $sneakPeekDuration, in: 1...15, step: 1) {
                    HStack {
                        Text("Sneak peek duration", comment: "How long the song-change sneak peek stays visible.")
                        Spacer()
                        Text(
                            Measurement(value: sneakPeekDuration, unit: UnitDuration.seconds),
                            format: .measurement(width: .wide, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)))
                        )
                        .foregroundStyle(.secondary)
                    }
                }
                .disabled(sneakPeekAlwaysVisible || !enableSneakPeek)
                HStack {
                    Stepper(value: $waitInterval, in: 0...10, step: 1) {
                        HStack {
                            Text("Media inactivity timeout")
                            Spacer()
                            Text(
                                Measurement(
                                    value: Defaults[.waitInterval],
                                    unit: UnitDuration.seconds
                                ),
                                format: .measurement(
                                    width: .wide,
                                    usage: .asProvided,
                                    numberFormatStyle: .number.precision(
                                        .fractionLength(0)
                                    )
                                )
                            )
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .settingsSearchAnchor(SearchKey.inactivityTimeout)
                Picker("Album art display", selection: $albumArtDisplayMode) {
                    ForEach(AlbumArtDisplayMode.allCases) { mode in
                        Text(mode.localizedString).tag(mode)
                    }
                }
                Picker(
                    selection: $hideNotchOption,
                    label:
                        HStack {
                            Text("Full screen behavior")
                            customBadge(text: "Beta")
                        }
                ) {
                    Text("Hide for all apps").tag(HideNotchOption.always)
                    Text("Hide for media app only").tag(
                        HideNotchOption.nowPlayingOnly)
                    Text("Hide only on displays without a notch").tag(HideNotchOption.withoutNotchOnly)
                    Text("Never hide").tag(HideNotchOption.never)
                }
                .settingsSearchAnchor(SearchKey.fullScreenBehavior)
                Defaults.Toggle(key: .hideNowPlayingWhenPlayerFrontmost) {
                    Text("Hide while the player app is in front")
                }
                .settingsSearchAnchor(SearchKey.hideWhenPlayerFrontmost)
                Picker("Menu bar overlap behavior", selection: $menuBarCollisionBehavior) {
                    ForEach(MenuBarCollisionBehavior.allCases) { behavior in
                        Text(LocalizedStringKey(behavior.rawValue)).tag(behavior)
                    }
                }
            } header: {
                Text("Media playback live activity")
            } footer: {
                Text("Detects menu bar items that would overlap the closed Now Playing pill and hides or makes it transparent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if hideNotchOption != .never {
                FullscreenActivitySettingsSection()
            }

            Section {
                MusicSlotConfigurationView()
                Picker("Skip interval", selection: skipIntervalSelectionBinding) {
                    ForEach(Self.presetSkipIntervals, id: \.self) { seconds in
                        Text("\(seconds) seconds").tag(seconds)
                    }
                    Text("Custom").tag(-1)
                }
                if isCustomSkipInterval {
                    HStack {
                        Text("Custom skip interval")
                        Spacer()
                        TextField("", value: customSkipIntervalBinding, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                            .multilineTextAlignment(.trailing)
                        Text("seconds")
                            .foregroundStyle(.secondary)
                        Stepper("", value: customSkipIntervalBinding, in: 1...300, step: 1)
                            .labelsHidden()
                    }
                }
                Defaults.Toggle(key: .enableLyrics) {
                    VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Show lyrics below artist name")
                        customBadge(text: "Beta")
                    }
                        if LXMusicOpenAPI.supports(musicManager.bundleIdentifier) {
                            Text("LX Music's own lyrics are used if the Open API is turned on in its settings.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .settingsSearchAnchor(SearchKey.lyrics)
                Defaults.Toggle(key: .showLiveLyrics) {
                    HStack {
                        Text("Show flowing lyrics below artist name")
                        customBadge(text: "Beta")
                    }
                }
                .settingsSearchAnchor(SearchKey.liveLyrics)
                Defaults.Toggle(key: .showRemainingTime) {
                    Text("Show remaining time instead of duration")
                }
                .settingsSearchAnchor(SearchKey.remainingTime)
                Defaults.Toggle(key: .browserTabSwitching) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Switch between browser tabs playing audio")
                        Text("Reads the browser's tab bar through Accessibility to list tabs playing sound (Firefox shows which ones), and opens the matching tab when you click the artwork.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: browserTabSwitching) { _, enabled in
                    guard enabled else { return }
                    Task { _ = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true) }
                }
                .settingsSearchAnchor(SearchKey.browserTabs)
            } header: {
                Text("Media controls")
            }  footer: {
                Text("Customize which controls appear in the music player. Volume expands when active. The Share control sends the song's title, artist, and album to Apple's iTunes Search API and to Odesli (song.link) to generate a shareable link.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .enableParallaxTilt) {
                    Text("3D parallax tilt on album art hover")
                }
                .settingsSearchAnchor(SearchKey.parallaxTilt)
                Defaults.Toggle(key: .enableFlipAnimation) {
                    Text("Flip album art on track change")
                }
                .settingsSearchAnchor(SearchKey.flipAnimation)
                Defaults.Toggle(key: .enableWavySlider) {
                    Text("Animated wavy progress bar")
                }
                .settingsSearchAnchor(SearchKey.wavySlider)
            } header: {
                Text("Media effects")
            } footer: {
                Text("Opt-in visual effects for the music player.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .coloredSpectrogram) {
                    Text("Colored spectrogram")
                }
                .settingsSearchAnchor(SearchKey.coloredSpectrogram)
                Defaults.Toggle(key: .realtimeAudioWaveform) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Real-time audio waveform")
                        Group {
                            if realtimeAudioWaveformSupported {
                                Text("Uses Accelerate FFT on the playing app's audio. Requires audio capture permission and uses slightly more CPU.")
                            } else {
                                Text("Requires macOS 14.2 or later. Update macOS to enable real-time audio waveform.")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .disabled(!realtimeAudioWaveformSupported)
                .settingsSearchAnchor(SearchKey.realtimeWaveform)
                Defaults.Toggle(key: .playerColorTinting) {
                    Text("Player tinting")
                }
                .settingsSearchAnchor(SearchKey.playerTinting)
                Defaults.Toggle(key: .lightingEffect) {
                    Text("Enable blur effect behind album art")
                }
                .settingsSearchAnchor(SearchKey.albumArtBlur)
                Defaults.Toggle(key: .showMediaSourceAppIcon) {
                    Text("Show source app icon on album art")
                }
                .settingsSearchAnchor(SearchKey.sourceAppIcon)
                Defaults.Toggle(key: .hidePlayerWhenAppClosed) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide player when the music app is closed")
                        Text("The calendar takes its place. Requires the calendar to be turned on.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!showCalendar)
                .settingsSearchAnchor(SearchKey.hidePlayerWhenAppClosed)
                Picker("Slider color", selection: $sliderColor) {
                    ForEach(SliderColorEnum.allCases, id: \.self) { option in
                        Text(option.localizedString)
                    }
                }
                .settingsSearchAnchor(SearchKey.sliderColor)
            } header: {
                Text("Player appearance")
            }

            LastFMSettingsSection()
            SpotifyQueueSettingsSection()
            AppleMusicPlayingNextSettingsSection()
            AppVolumeSettingsSection()
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Media")
        .task {
            musicManager.ensureNowPlayingAvailabilityChecked()
        }
    }

    private var usesYouTubeMusic: Bool {
        if enableMultipleMediaSources {
            return mediaSourcePriority.enabledTypesInPriority.contains(.youtubeMusic)
        }
        return musicManager.preferredMediaController == .youtubeMusic
    }

    private var validPearPort: Int? {
        guard let port = Int(pearPortText), YouTubeMusicConfiguration.validPorts.contains(port) else { return nil }
        return port
    }

    private func applyPearPort() {
        guard let port = validPearPort else { return }
        pearAPIPort = port
    }

    private var mediaControllerSelection: Binding<MediaControllerType> {
        Binding(
            get: { musicManager.preferredMediaController },
            set: { selectedController in
                guard selectedController != musicManager.preferredMediaController else { return }
                musicManager.selectMediaController(selectedController)
            }
        )
    }

    @ViewBuilder
    private var mediaSourceFooter: some View {
        let availability = musicManager.nowPlayingAvailability

        if enableMultipleMediaSources {
            VStack(alignment: .leading, spacing: 6) {
                footerText(
                    "The notch shows whichever enabled source is playing, preferring the one higher in the list. 'Now Playing' works with all media apps and stays last."
                )
                if mediaSourcePriority.enabledTypesInPriority.contains(.nowPlaying) {
                    if availability == .checking {
                        footerText("Checking Now Playing availability...")
                    } else if let message = availability.settingsMessage {
                        footerText(message)
                        if availability.offersManualRetry {
                            Button("Check Again") {
                                musicManager.refreshNowPlayingAvailability()
                            }
                            .font(.caption)
                        }
                    }
                }
            }
        } else if availability == .checking {
            footerText("Checking Now Playing availability...")
        } else if let message = availability.settingsMessage {
            VStack(alignment: .leading, spacing: 6) {
                footerText(message)

                if musicManager.preferredMediaController == .nowPlaying,
                   let effectiveController = musicManager.effectiveMediaController,
                   effectiveController != .nowPlaying {
                    if availability.usesTemporaryFallback {
                        footerText(
                            LocalizedStringResource(
                                "Using \(effectiveController.localizedString) temporarily. Your Now Playing preference is preserved.",
                                comment: "Media settings footer for a temporary Now Playing fallback. The placeholder is the active fallback source."
                            )
                        )
                    } else {
                        footerText(
                            LocalizedStringResource(
                                "Using \(effectiveController.localizedString) instead. Your Now Playing preference is preserved.",
                                comment: "Media settings footer for a non-recoverable Now Playing setup failure. The placeholder is the active fallback source."
                            )
                        )
                    }
                }

                if availability.offersManualRetry {
                    Button("Check Again") {
                        musicManager.refreshNowPlayingAvailability()
                    }
                    .font(.caption)
                }
            }
        } else {
            footerText(
                "'Now Playing' was the only option on previous versions and works with all media apps."
            )
        }
    }

    private func footerText(_ text: LocalizedStringResource) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .font(.caption)
    }

    private var skipIntervalSelectionBinding: Binding<Int> {
        Binding(
            get: {
                if isCustomSkipInterval || !Self.presetSkipIntervals.contains(skipInterval) {
                    return -1
                }
                return skipInterval
            },
            set: { newValue in
                if newValue == -1 {
                    isCustomSkipInterval = true
                } else {
                    isCustomSkipInterval = false
                    skipInterval = newValue
                }
            }
        )
    }

    private var customSkipIntervalBinding: Binding<Int> {
        Binding(
            get: { max(1, min(300, skipInterval)) },
            set: { newValue in
                skipInterval = max(1, min(300, newValue))
            }
        )
    }
}

extension MediaSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case musicSource
        case multipleSources
        case musicLiveActivity
        case sneakPeek
        case sneakPeekStyle
        case sneakPeekInMenuBar
        case inactivityTimeout
        case fullScreenBehavior
        case fullscreenActivities
        case hideWhenPlayerFrontmost
        case quickControls
        case lyrics
        case liveLyrics
        case remainingTime
        case browserTabs
        case coloredSpectrogram
        case realtimeWaveform
        case playerTinting
        case albumArtBlur
        case sourceAppIcon
        case hidePlayerWhenAppClosed
        case sliderColor
        case parallaxTilt
        case flipAnimation
        case wavySlider
        case lastFMScrobbling
        case spotifyQueue
        case appleMusicPlayingNext
        case appVolume

        static let tab = SettingsTab.media

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .musicSource: .init("Music Source", section: "Media Source")
            case .multipleSources:
                .init("Use multiple media sources", section: "Media Source", keywords: ["Priority"])
            case .musicLiveActivity:
                .init("Show music live activity", section: "Media playback live activity")
            case .sneakPeek:
                .init("Show sneak peek on playback changes", section: "Media playback live activity")
            case .sneakPeekStyle: .init("Sneak Peek Style", section: "Media playback live activity")
            case .sneakPeekInMenuBar: .init("Keep sneak peek in the menu bar on displays without a notch", section: "Media playback live activity")
            case .inactivityTimeout:
                .init("Media inactivity timeout", section: "Media playback live activity")
            case .fullScreenBehavior: .init("Full screen behavior", section: "Media playback live activity")
            case .fullscreenActivities: .init("Show over full-screen apps", keywords: ["timer", "meetings", "battery", "fullscreen"])
            case .hideWhenPlayerFrontmost: .init("Hide while the player app is in front", section: "Media playback live activity")
            case .quickControls: .init("Quick controls on the closed notch", keywords: ["play", "pause", "artwork"])
            case .lyrics: .init("Show lyrics below artist name", section: "Media controls")
            case .liveLyrics:
                .init("Show flowing lyrics below artist name", section: "Media controls", keywords: ["Karaoke"])
            case .remainingTime: .init("Show remaining time instead of duration", section: "Media controls")
            case .browserTabs:
                .init("Switch between browser tabs playing audio", section: "Media controls", keywords: ["Firefox", "YouTube", "Tabs"])
            case .coloredSpectrogram: .init("Colored spectrogram", section: "Player appearance")
            case .realtimeWaveform: .init("Real-time audio waveform", section: "Player appearance")
            case .playerTinting: .init("Player tinting", section: "Player appearance")
            case .albumArtBlur: .init("Enable blur effect behind album art", section: "Player appearance")
            case .sourceAppIcon: .init("Show source app icon on album art", section: "Player appearance")
            case .hidePlayerWhenAppClosed: .init("Hide player when the music app is closed", section: "Player appearance")
            case .sliderColor: .init("Slider color", section: "Player appearance")
            case .parallaxTilt: .init("3D parallax tilt on album art hover", section: "Media effects")
            case .flipAnimation: .init("Flip album art on track change", section: "Media effects")
            case .wavySlider: .init("Animated wavy progress bar", section: "Media effects")
            case .lastFMScrobbling:
                .init("Scrobble to last.fm", section: "last.fm Scrobbling", keywords: ["Last.fm", "Scrobbling"])
            case .spotifyQueue:
                .init("Show Spotify queue", section: "Spotify Queue", keywords: ["Spotify", "Queue", "Up next"])
            case .appleMusicPlayingNext:
                .init("Show Apple Music's Playing Next list", section: "Apple Music Playing Next", keywords: ["Music", "Queue", "Up next"])
            case .appVolume:
                .init("Per-app volume", section: "App Volume", keywords: ["Mixer", "Mute", "Volume", "Sound"])
            }
        }
    }
}
