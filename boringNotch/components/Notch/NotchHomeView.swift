//
//  NotchHomeView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-18.
//  Modified by Harsh Vardhan Goswami & Richard Kunkli & Mustafa Ramadan & Dimitris Chatzigeorgiou
//

import Combine
import Defaults
import SwiftUI

// MARK: - Music Player Components

struct MusicPlayerView: View {
    @EnvironmentObject var vm: BoringViewModel
    let albumArtNamespace: Namespace.ID
    let horizontalMediaGestureFeedback: CGFloat
    @Binding var isHoveringMusicArea: Bool

    var body: some View {
        HStack {
            AlbumArtView(vm: vm, albumArtNamespace: albumArtNamespace).frame(width: 120).padding(.all, 5 * (vm.notchSize.height / 190))
            MusicControlsView(horizontalMediaGestureFeedback: horizontalMediaGestureFeedback)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringMusicArea = hovering
        }
        .onDisappear {
            isHoveringMusicArea = false
        }
    }
}

struct AlbumArtView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var vm: BoringViewModel
    let albumArtNamespace: Namespace.ID
    @Default(.showMediaSourceAppIcon) private var showMediaSourceAppIcon

    @Default(.enableParallaxTilt) private var enableParallaxTilt
    @Default(.enableFlipAnimation) private var enableFlipAnimation
    @Default(.browserTabSwitching) private var browserTabSwitching
    @Default(.enableGestures) private var enableGestures
    @Default(.enableHorizontalMediaGestures) private var enableHorizontalMediaGestures

    var body: some View {
        let artwork = ZStack(alignment: .bottomTrailing) {
            if Defaults[.lightingEffect] {
                albumArtBackground
            }
            albumArtButton
        }
        // Swipe over the artwork to switch between browser tabs playing audio, unless horizontal
        // swipes already change the track
        if browserTabSwitching && !(enableGestures && enableHorizontalMediaGestures) {
            artwork.horizontalSwipe { direction in
                guard musicManager.audioSources.count > 1 else { return }
                musicManager.switchAudioSource(by: direction == .left ? 1 : -1)
            }
        } else {
            artwork
        }
    }

    private var albumArtBackground: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable().scaledToFit()
            .clipShape(
                RoundedRectangle(
                    cornerRadius: MusicPlayerImageSizes.cornerRadiusInset.opened)
            )
            .scaleEffect(x: 1.3, y: 1.4)
            .rotationEffect(.degrees(92))
            .blur(radius: 40)
            .opacity(musicManager.displayIsPlaying ? 0.5 : 0)
    }

    private var albumArtButton: some View {
        ZStack {
            Button {
                musicManager.openMusicApp()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    albumArtImage
                    appIconOverlay
                }
            }
            .buttonStyle(PlainButtonStyle())
            .scaleEffect(musicManager.displayIsPlaying ? 1 : 0.85)

            albumArtDarkOverlay
        }
    }

    private var albumArtDarkOverlay: some View {
        Rectangle()
            .foregroundColor(Color.black)
            .opacity(musicManager.displayIsPlaying ? 0 : 0.8)
            .blur(radius: 50)
            .allowsHitTesting(false)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Album art, or the browser's icon when the island follows a tab the browser doesn't report as Now Playing
    private var shownArtwork: NSImage {
        guard musicManager.isShowingOtherSource, let bundleID = musicManager.bundleIdentifier else { return musicManager.albumArt }
        return appIconAsNSImage(for: bundleID) ?? musicManager.albumArt
    }

    private var albumArtImage: some View {
        let artwork = shownArtwork
        return ZStack {
            Image(nsImage: artwork)
                .interpolation(.high)
                .resizable().scaledToFit()
                .blendMode(.plusLighter)
                .id(ObjectIdentifier(artwork))
                .transition(reduceMotion ? .identity : .opacity)
        }
            // Blend the two images together without adding the background.
            .compositingGroup()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28),
                       value: ObjectIdentifier(artwork))
            .clipShape(
                RoundedRectangle(
                    cornerRadius: MusicPlayerImageSizes.cornerRadiusInset.opened)
            )
            .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
            .rotation3DEffect(
                .degrees(enableFlipAnimation && !reduceMotion && musicManager.isFlipping ? 90 : 0),
                axis: (x: 0, y: 1, z: 0)
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: musicManager.isFlipping)
            .modifier(ParallaxTiltModifier(enabled: enableParallaxTilt && !reduceMotion))
    }

    @ViewBuilder
    private var appIconOverlay: some View {
        // The browser's icon standing in for another tab's artwork needs no corner badge
        if showMediaSourceAppIcon && vm.notchState == .open && !musicManager.usingAppIconForArtwork
            && !musicManager.isShowingOtherSource {
            appIcon(for: musicManager.bundleIdentifier ?? MediaAppBundleID.appleMusic)
                .resizable().scaledToFit()
                .frame(width: 30, height: 30)
                .offset(x: 10, y: 10)
                .transition(.scale.combined(with: .opacity))
                .zIndex(2)
        }
    }
}

struct MusicControlsView: View {
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject var musicManager = MusicManager.shared
    @EnvironmentObject var vm: BoringViewModel
    let horizontalMediaGestureFeedback: CGFloat
    @State private var sliderValue: Double = 0
    @State private var dragging: Bool = false
    @State private var lastDragged: Date = .distantPast
    @Default(.musicControlSlots) private var slotConfig
    @Default(.musicControlSlotLimit) private var slotLimit
    @Default(.showRemainingTime) private var showRemainingTime
    @Default(.showLiveLyrics) private var showLiveLyrics
    @Default(.browserTabSwitching) private var browserTabSwitching
    @Default(.showPlaylistButton) private var showPlaylistButton
    @Default(.homeShowsPlaylists) private var homeShowsPlaylists

    var body: some View {
        VStack(alignment: .leading, spacing: showsLyricsStrip ? 2 : nil) {
            songInfoAndSlider
                .drawingGroup()
                .compositingGroup()
                .overlay(alignment: .topTrailing) {
                    HStack(alignment: .top, spacing: 4) {
                        PlayingSourceSwitcher()
                            .padding(.top, showsLyricsStrip ? 2 : 10)
                        audioSourceSwitcher
                    }
                }
            slotToolbar
        }
        .buttonStyle(PlainButtonStyle())
        // Reads the browser's tabs while the player is visible; turning the setting off forgets them
        .task(id: browserTabSwitching) {
            musicManager.refreshAudioSources()
            guard browserTabSwitching else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                musicManager.refreshAudioSources()
            }
        }
    }

    /// Room kept free next to the title for the source arrows
    private var switcherReservedWidth: CGFloat {
        (musicManager.audioSources.count > 1 ? 68 : 0)
            + (PlayingSourceSwitcher.isShown(musicManager) ? PlayingSourceSwitcher.width + 4 : 0)
    }

    /// Arrows to cycle between browser tabs that play audio
    @ViewBuilder
    private var audioSourceSwitcher: some View {
        if musicManager.audioSources.count > 1 {
            HStack(spacing: 4) {
                Button {
                    musicManager.switchAudioSource(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                Text("\((musicManager.audioSourceIndex ?? 0) + 1)/\(musicManager.audioSources.count)")
                    .monospacedDigit()
                Button {
                    musicManager.switchAudioSource(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.gray)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.1)))
            .help(musicManager.currentAudioSource?.title ?? "")
            .padding(.top, showsLyricsStrip ? 2 : 10)
        }
    }

    private var showsLyricsStrip: Bool {
        showLiveLyrics && !musicManager.songTitle.isEmpty && lyrics.hasContent
    }

    private var songInfoAndSlider: some View {
        GeometryReader { geo in
            // The lyrics strip is taller than a text line, so the rest moves closer together.
            VStack(alignment: .leading, spacing: showsLyricsStrip ? 2 : 4) {
                HStack(alignment: .top, spacing: 4) {
                    songInfo(width: geo.size.width - (hasPlaylistButton ? 34 : 0))
                    if hasPlaylistButton {
                        HoverButton(icon: "music.note.list", iconColor: homeShowsPlaylists ? .effectiveAccent : .white) {
                            withAnimation(.smooth) { homeShowsPlaylists.toggle() }
                        }
                        .help(homeShowsPlaylists ? "Hide playlists" : "Choose a playlist")
                    }
                }
                if otherSource == nil {
                    musicSlider
                }
            }
        }
        .padding(.top, showsLyricsStrip ? 2 : 10)
        .padding(.leading, 5)
    }

    /// The tab shown instead of the browser's Now Playing, if any
    private var otherSource: AudioSource? {
        musicManager.isShowingOtherSource ? musicManager.currentAudioSource : nil
    }

    private var showsExplicitBadge: Bool {
        otherSource == nil && musicManager.isExplicit
    }
    private var hasPlaylistButton: Bool { showPlaylistButton && SpotifyLibrary.isInstalled }

    private func songInfo(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 4) {
                MarqueeText(
                    otherSource?.displayTitle ?? musicManager.songTitle,
                    font: .headline,
                    color: .white,
                    frameWidth: max(width - switcherReservedWidth - (showsExplicitBadge ? 17 : 0), 0)
                )
                if showsExplicitBadge {
                    ExplicitContentBadge(size: 13)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: showsExplicitBadge)

            MarqueeText(
                otherSource?.siteName ?? musicManager.artistName,
                font: .headline,
                color: Defaults[.playerColorTinting]
                    ? Color(nsColor: musicManager.avgColor)
                        .ensureMinimumBrightness(factor: 0.6) : .gray,
                frameWidth: width
            )
            .fontWeight(.medium)
            // Lyrics belong to the Now Playing track, not to another tab shown instead
            if otherSource != nil {
                EmptyView()
            } else if showsLyricsStrip {
                LiveLyricsView(width: width)
            } else if Defaults[.enableLyrics] && !showLiveLyrics {
                TimelineView(.animation(
                    minimumInterval: 0.25,
                    paused: !musicManager.isPlaying || lyrics.syncedLyrics.isEmpty
                )) { timeline in
                    let currentElapsed: Double = {
                        guard musicManager.isPlaying else { return musicManager.elapsedTime }
                        let delta = timeline.date.timeIntervalSince(musicManager.timestampDate)
                        let progressed = musicManager.elapsedTime + (delta * musicManager.playbackRate)
                        return min(max(progressed, 0), musicManager.songDuration)
                    }()
                    let lyricDisplay: (line: String, displayDuration: Double?, animationID: Double?) = {
                        if lyrics.isFetchingLyrics { return ("Loading lyrics…", nil, nil) }
                        if !lyrics.syncedLyrics.isEmpty {
                            let context = lyrics.lyricLineContext(at: currentElapsed)
                            let displayDuration = context.endTime.map { max($0 - currentElapsed, 0) }
                            return (context.text, displayDuration, context.startTime)
                        }
                        let trimmed = musicManager.currentLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
                        let line = trimmed.isEmpty ? "No lyrics found" : trimmed.replacingOccurrences(of: "\n", with: " ")
                        return (line, nil, nil)
                    }()
                    let line = lyricDisplay.line
                    let isPersian = line.unicodeScalars.contains { scalar in
                        let v = scalar.value
                        return v >= 0x0600 && v <= 0x06FF
                    }
                    let lyricFont: Font = isPersian
                        ? .custom("Vazirmatn-Regular", size: NSFont.preferredFont(forTextStyle: .subheadline).pointSize)
                        : .subheadline
                    TimedLyricText(
                        line,
                        font: lyricFont,
                        nsFont: .subheadline,
                        color: musicManager.isFetchingLyrics ? .gray.opacity(0.7) : .gray,
                        displayDuration: lyricDisplay.displayDuration,
                        animationID: lyricDisplay.animationID,
                        frameWidth: width
                    )
                    .lineLimit(1)
                    .opacity(musicManager.isPlaying ? 1 : 0)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .bottom)),
                        removal: .opacity.combined(with: .move(edge: .top))
                    ))
                    .id(line)
                    .animation(.easeInOut(duration: 0.5), value: line)
                }
            }
        }
    }

    private var musicSlider: some View {
        MusicPlaybackTimeline(playbackRate: musicManager.playbackRate) { date in
            MusicSliderView(
                sliderValue: $sliderValue,
                duration: $musicManager.songDuration,
                lastDragged: $lastDragged,
                color: musicManager.avgColor,
                dragging: $dragging,
                currentDate: date,
                timestampDate: musicManager.timestampDate,
                elapsedTime: musicManager.elapsedTime,
                playbackRate: musicManager.playbackRate,
                isPlaying: musicManager.isPlaying,
                onValueChange: { newValue in
                    MusicManager.shared.seek(to: newValue)
                },
                trailingLabel: showRemainingTime ? .remaining : .duration
            )
            .padding(.top, 5)
            .frame(height: 36)
        }
        .allowsHitTesting(musicManager.channelPolicy.seek == .supported)
        .opacity(musicManager.channelPolicy.seek == .supported ? 1 : 0.35)
    }

    private var slotToolbar: some View {
        // Keyed by the control's own identity (not array offset) so that
        // reordering/resetting the layout *moves* a slot's view instead of
        // destroying and recreating it. This matters especially for .share,
        // whose Menu is an AppKit-backed view already known to be fragile
        // around teardown/recreation (see git history for prior Menu geometry
        // fixes) -- offset-keying would tear it down and rebuild it every time
        // its position changes, e.g. on "Reset to Defaults". Real controls are
        // enforced unique across the array by the slot-editor's drag logic, so
        // only `.none` filler slots (which can repeat) need an index suffix.
        let slots = activeSlots.enumerated().map { index, slot in
            (id: slot == .none ? "none-\(index)" : slot.rawValue, slot: slot)
        }
        return HStack(spacing: 6) {
            ForEach(slots, id: \.id) { item in
                slotView(for: item.slot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var activeSlots: [MusicControlButton] {
        let sanitizedLimit = min(
            max(slotLimit, MusicControlButton.minSlotCount),
            MusicControlButton.maxSlotCount
        )
        let padded = slotConfig.padded(to: sanitizedLimit, filler: .none)
        var result = Array(padded.prefix(sanitizedLimit))
        // If calendar and camera are both visible alongside music, hide the edge slots
        let shouldHideEdges = Defaults[.showCalendar] && Defaults[.showMirror] && vm.camera.cameraAvailable && vm.camera.isSessionRunning
        if shouldHideEdges && result.count >= 5 {
            result = Array(result.dropFirst().dropLast())
        }

        return result.hidingFavorite(unless: musicManager.channelPolicy.favorite == .supported)
    }

    private func slotView(for slot: MusicControlButton) -> some View {
        MusicControlSlotButton(
            slot: slot,
            horizontalMediaGestureFeedback: horizontalMediaGestureFeedback
        )
    }
}

/// A single transport button, shared by the standard and compact layouts so
/// both render the exact same controls — sizing, glyphs, swipe-to-skip
/// bounce — and can't drift apart.
struct MusicControlSlotButton: View {
    @ObservedObject var musicManager = MusicManager.shared
    @Default(.skipInterval) private var skipInterval
    @Default(.enableSpotifyQueue) private var enableSpotifyQueue
    @Default(.appleMusicPlayingNextEnabled) private var appleMusicPlayingNextEnabled
    @Default(.appVolumeMixerEnabled) private var appVolumeMixerEnabled
    let slot: MusicControlButton
    let horizontalMediaGestureFeedback: CGFloat

    var body: some View {
        Group {
            switch slot {
            case .shuffle:
                HoverButton(icon: "shuffle", iconColor: musicManager.isShuffled ? .red : .primary, scale: .medium) {
                    MusicManager.shared.toggleShuffle()
                }
            case .previous:
                HoverButton(icon: "backward.fill", scale: .medium) {
                    MusicManager.shared.previousTrack()
                }
                .scaleEffect(horizontalMediaGestureFeedback > 0 ? 1.12 : 1)
                .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.62), value: horizontalMediaGestureFeedback)
            case .playPause:
                HoverButton(icon: musicManager.displayIsPlaying ? "pause.fill" : "play.fill", scale: .large) {
                    MusicManager.shared.togglePlay()
                }
            case .next:
                HoverButton(icon: "forward.fill", scale: .medium) {
                    MusicManager.shared.nextTrack()
                }
                .scaleEffect(horizontalMediaGestureFeedback < 0 ? 1.12 : 1)
                .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.62), value: horizontalMediaGestureFeedback)
            case .repeatMode:
                HoverButton(icon: repeatIcon, iconColor: repeatIconColor, scale: .medium) {
                    MusicManager.shared.toggleRepeat()
                }
            case .mediaOutput:
                MediaOutputSlotButton()
            case .volume:
                VolumeControlView()
            case .favorite:
                FavoriteControlButton()
            case .goBackward:
                let interval = max(1, skipInterval)
                HoverButton(icon: MusicControlButton.backwardIconName(for: interval), scale: .medium) {
                    MusicManager.shared.skip(seconds: -TimeInterval(interval))
                }
            case .goForward:
                let interval = max(1, skipInterval)
                HoverButton(icon: MusicControlButton.forwardIconName(for: interval), scale: .medium) {
                    MusicManager.shared.skip(seconds: TimeInterval(interval))
                }
            case .share:
                ShareButtonOverlay()
            case .queue:
                if showsAppleMusicPlayingNext {
                    AppleMusicPlayingNextControlButton()
                } else if enableSpotifyQueue {
                    SpotifyQueueControlButton()
                } else {
                    Color.clear.frame(height: 1)
                }
            case .appVolume:
                if appVolumeMixerEnabled {
                    AppVolumeControlButton()
                } else {
                    Color.clear.frame(height: 1)
                }
            case .none:
                Color.clear.frame(height: 1)
            }
        }
        // Volume & Favorite render their own disabled visuals from channelPolicy; the rest are greyed here.
        .disabled(rendersOwnGating ? false : channelSupport == .disabled)
        .opacity(rendersOwnGating || channelSupport == .supported ? 1 : 0.35)
        .help(slot.actionLabel(isPlaying: musicManager.isPlaying, isFavorite: musicManager.isFavoriteTrack))
        .accessibilityLabel(slot.actionLabel(isPlaying: musicManager.isPlaying, isFavorite: musicManager.isFavoriteTrack))
        .accessibilityHidden(slot == .none)
    }

    private var rendersOwnGating: Bool {
        slot == .volume || slot == .favorite
    }

    /// The queue control shows Apple Music's list while Music is the playing app and the list is
    /// switched on; otherwise the Spotify queue.
    private var showsAppleMusicPlayingNext: Bool {
        appleMusicPlayingNextEnabled && musicManager.bundleIdentifier == MusicPlayingNextParser.musicBundleIdentifier
    }

    private var channelSupport: ChannelSupport {
        switch slot {
        case .shuffle:                return musicManager.channelPolicy.shuffle
        case .previous:               return musicManager.channelPolicy.previous
        case .playPause:              return musicManager.channelPolicy.playPause
        case .next:                   return musicManager.channelPolicy.next
        case .repeatMode:             return musicManager.channelPolicy.repeatMode
        case .volume:                 return musicManager.channelPolicy.volume
        case .favorite:               return musicManager.channelPolicy.favorite
        case .goBackward, .goForward: return musicManager.channelPolicy.seek
        case .share, .mediaOutput, .queue, .appVolume, .none: return .supported
        }
    }

    private var repeatIcon: String {
        switch musicManager.repeatMode {
        case .off:
            return "repeat"
        case .all:
            return "repeat"
        case .one:
            return "repeat.1"
        }
    }

    private var repeatIconColor: Color {
        switch musicManager.repeatMode {
        case .off:
            return .primary
        case .all, .one:
            return .red
        }
    }
}

struct MusicPlaybackTimeline<Content: View>: View {
    let playbackRate: Double
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        TimelineView(.animation(minimumInterval: playbackRate > 0 ? musicPlaybackTickInterval : nil)) { context in
            content(context.date)
        }
    }
}

private let musicPlaybackTickInterval: TimeInterval = 0.2

struct FavoriteControlButton: View {
    @ObservedObject var musicManager = MusicManager.shared

    var body: some View {
        HoverButton(icon: iconName, iconColor: iconColor, scale: .medium) {
            MusicManager.shared.toggleFavoriteTrack()
        }
    }

    private var iconName: String {
        musicManager.isFavoriteTrack ? "heart.fill" : "heart"
    }

    private var iconColor: Color {
        musicManager.isFavoriteTrack ? .red : .primary
    }
}

/// Audio-output slot for a control row. Shows where audio is going and
/// switches it, via a popover device picker. Both layouts use this through
/// MusicControlSlotButton.
struct MediaOutputSlotButton: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var routeManager = AudioRouteManager.shared
    @State private var showingPicker = false
    @State private var isHoveringButton = false
    @State private var isHoveringPopover = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        HoverButton(icon: routeSymbol, scale: .medium) {
            // Enumerate on open rather than polling: devices come and go
            // (AirPods connecting, a display waking) and a list built at
            // launch would be stale by the time anyone opened it.
            if routeManager.devices.isEmpty {
                // A popover sizes its window once, at presentation. Opening
                // on the empty placeholder would size it to that and
                // truncate names that arrive a moment later.
                routeManager.refreshDevices { showingPicker = true }
            } else {
                routeManager.refreshDevices()
                showingPicker.toggle()
            }
        }
        .onHover { hovering in
            isHoveringButton = hovering
            if hovering {
                hideTask?.cancel()
                hideTask = nil
            } else {
                scheduleHideIfNeeded()
            }
        }
        .popover(isPresented: $showingPicker, arrowEdge: .bottom) {
            AudioOutputPicker(routeManager: routeManager) {
                showingPicker = false
            }
            .onHover { hovering in
                isHoveringPopover = hovering
                if hovering {
                    hideTask?.cancel()
                    hideTask = nil
                } else {
                    scheduleHideIfNeeded()
                }
            }
        }
        .onChange(of: showingPicker) { _, isShowing in
            vm.isPopoverActive = isShowing
        }
        .onDisappear {
            hideTask?.cancel()
            hideTask = nil
            vm.isPopoverActive = false
        }
    }

    /// Prefer the live device's own icon; fall back to the resolver's
    /// classification before the first enumeration has run.
    private var routeSymbol: String {
        routeManager.activeDevice?.iconName ?? AudioOutputRouteResolver.shared.outputRouteSymbol()
    }

    private func scheduleHideIfNeeded() {
        if isHoveringButton || isHoveringPopover { return }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await MainActor.run { withAnimation { showingPicker = false } }
        }
    }
}

// Internal so the compact layout's slot row can share the padding rule.
extension Array where Element == MusicControlButton {
    func padded(to length: Int, filler: MusicControlButton) -> [MusicControlButton] {
        if count >= length { return self }
        return self + Array(repeating: filler, count: length - count)
    }

    /// Drops the favorite slot while the current player can't read or change
    /// favorites (Spotify exposes no like state to AppleScript or Now Playing),
    /// so the row closes up instead of showing a dead heart.
    func hidingFavorite(unless canFavorite: Bool) -> [MusicControlButton] {
        canFavorite ? self : filter { $0 != .favorite }
    }
}

// MARK: - Volume Control View

struct VolumeControlView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @State private var volumeSliderValue: Double = 0.5
    @State private var dragging: Bool = false
    @State private var showVolumeSlider: Bool = false
    @State private var lastVolumeUpdateTime: Date = Date.distantPast
    private let volumeUpdateThrottle: TimeInterval = 0.1

    private var volumeSupported: Bool { musicManager.channelPolicy.volume == .supported }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: {
                if volumeSupported {
                    withAnimation(.easeInOut(duration: 0.12)) {
                        showVolumeSlider.toggle()
                    }
                }
            }) {
                Image(systemName: volumeIcon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(volumeSupported ? .white : .gray)
                    .frame(width: 30, height: 30)
                    .notchGlassControl(in: Capsule())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!volumeSupported)
            .help(MusicControlButton.volume.label)
            .accessibilityLabel(MusicControlButton.volume.label)

            if showVolumeSlider && volumeSupported {
                CustomSlider(
                    value: $volumeSliderValue,
                    range: 0.0...1.0,
                    color: .white,
                    dragging: $dragging,
                    lastDragged: .constant(Date.distantPast),
                    onValueChange: { newValue in
                        MusicManager.shared.setVolume(to: newValue)
                    },
                    onDragChange: { newValue in
                        let now = Date()
                        if now.timeIntervalSince(lastVolumeUpdateTime) > volumeUpdateThrottle {
                            MusicManager.shared.setVolume(to: newValue)
                            lastVolumeUpdateTime = now
                        }
                    }
                )
                .frame(width: 48, height: 8)
                .accessibilityLabel(MusicControlButton.volume.label)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .clipped()
        .onReceive(musicManager.$volume) { volume in
            if !dragging {
                volumeSliderValue = volume
            }
        }
        .onReceive(musicManager.$channelPolicy) { policy in
            if policy.volume != .supported {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showVolumeSlider = false
                }
            }
        }
        .onChange(of: showVolumeSlider) { _, isShowing in
            if isShowing {
                // Sync volume from app when slider appears
                Task {
                    await MusicManager.shared.syncVolumeFromActiveApp()
                }
            }
        }
        .onDisappear {
            // volumeUpdateTask?.cancel() // No longer needed
        }
    }

    /// Level-reactive speaker waves (v2.7.3 behavior). The route-device
    /// glyphs (AirPods, headphones, …) that replaced these belong to the
    /// media-output button beside this slot — duplicating them here made
    /// volume and output indistinguishable and static while dragging.
    private var volumeIcon: String {
        if !volumeSupported {
            return "speaker.slash"
        } else if volumeSliderValue == 0 {
            return "speaker.slash.fill"
        } else if volumeSliderValue < 0.33 {
            return "speaker.1.fill"
        } else if volumeSliderValue < 0.66 {
            return "speaker.2.fill"
        } else {
            return "speaker.3.fill"
        }
    }
}

// MARK: - Main View

struct NotchHomeView: View {
    @EnvironmentObject var vm: BoringViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Default(.showCalendar) private var showCalendar
    @Default(.showRecentShelfItemOnHome) private var showRecentShelfItemOnHome
    @ObservedObject private var shelfState = ShelfStateViewModel.shared
    @Default(.showHomeBrightnessSlider) private var showHomeBrightnessSlider
    @Default(.showPlaylistButton) private var showPlaylistButton
    @Default(.homeShowsPlaylists) private var homeShowsPlaylists
    let albumArtNamespace: Namespace.ID
    let horizontalMediaGestureFeedback: CGFloat
    @Binding var isHoveringMusicArea: Bool
    @Default(.hidePlayerWhenAppClosed) private var hidePlayerWhenAppClosed

    var body: some View {
        mainContent
            .transition(.opacity)
    }

    private var shouldShowCamera: Bool {
        Defaults[.showMirror] && vm.camera.cameraAvailable && vm.camera.isSessionRunning
    }

    /// The calendar tab must be on, otherwise the user has not asked to see a calendar at all.
    private var shouldHideMusicPlayer: Bool {
        hidePlayerWhenAppClosed && vm.isMusicAppClosed && showCalendar
    }

    /// Music and the calendar used to share one "home" tab. They are now
    /// separate tabs, so the calendar only appears here in place of a hidden player.
    private var mainContent: some View {
        HStack(alignment: .top, spacing: shouldShowCamera ? 10 : 15) {
            if shouldHideMusicPlayer {
                CalendarView()
                    .frame(maxWidth: .infinity)
                    .onHover { vm.isHoveringCalendar = $0 }
                    .onDisappear { vm.isHoveringCalendar = false }
                    .environmentObject(vm)
                    .transition(.opacity)
            } else {
                MusicPlayerView(
                    albumArtNamespace: albumArtNamespace,
                    horizontalMediaGestureFeedback: horizontalMediaGestureFeedback,
                    isHoveringMusicArea: $isHoveringMusicArea
                )
                .transition(.opacity)
            }

            if showPlaylistButton && homeShowsPlaylists && SpotifyLibrary.isInstalled {
                PlaylistPicker()
                    .frame(width: shouldShowCamera ? 170 : 215)
                    // Scrolling the list must not close the notch.
                    .onHover { vm.isHoveringCalendar = $0 }
                    .onDisappear { vm.isHoveringCalendar = false }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if shouldShowCamera {
                CameraPreviewView(camera: vm.camera)
                    .scaledToFit()
                    .opacity(vm.notchState == .closed ? 0 : 1)
                    .animation(.interactiveSpring(response: 0.32, dampingFraction: 0.76, blendDuration: 0), value: shouldShowCamera)
                
            }

            if showRecentShelfItemOnHome, let item = shelfState.mostRecentHomeItem {
                VStack {
                    Spacer(minLength: 0)
                    RecentShelfItemPanel(item: item)
                        .id(item.id)
                    Spacer(minLength: 0)
                }
            }

            if showHomeBrightnessSlider {
                HomeBrightnessSliders()
            }
        }
        .animation(
            reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86),
            value: showCalendar
        )
        .transition(.opacity)
        .blur(radius: vm.notchState == .closed ? 30 : 0)
    }
}

/// The calendar's own tab. It owns its full width so the week/dial header and
/// the event list get the room the combined home layout never gave them.
struct NotchCalendarView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Default(.calendarTabLayout) private var layout
    @Default(.showMonthOnHome) private var showMonthOnHome

    private var mirrorShowing: Bool {
        Defaults[.showMirror] && vm.camera.cameraAvailable && vm.camera.isSessionRunning
    }

    var body: some View {
        Group {
            switch layout {
            case .timeline:
                HomeCalendarView()
                    .frame(width: mirrorShowing ? 190 : showMonthOnHome ? 240 : 315)
                    .onDisappear { vm.isHoveringCalendar = false }
            case .dayStack:
                CalendarTimelineView()
                    .onDisappear { vm.isHoveringCalendar = false }
            case .dial:
                CalendarView()
                    .frame(width: mirrorShowing ? 170 : 215)
            case .verticalDial:
                CalendarView(dialAxis: .vertical)
                    .frame(width: mirrorShowing ? 215 : 300)
            }
        }
            .onHover { hovering in
                vm.isHoveringCalendar = hovering
            }
            .environmentObject(vm)
            .transition(.opacity)
            .blur(radius: vm.notchState == .closed ? 30 : 0)
    }
}

/// The newest shelf item beside the player, so it can be dragged out or opened without switching to the shelf tab.
private struct RecentShelfItemPanel: View {
    let item: ShelfItem
    @StateObject private var viewModel: ShelfItemViewModel

    init(item: ShelfItem) {
        self.item = item
        _viewModel = StateObject(wrappedValue: ShelfItemViewModel(item: item))
    }

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: viewModel.thumbnail ?? viewModel.icon)
                .resizable().scaledToFit()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(viewModel.displayName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(height: 30, alignment: .top)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 10)
        .frame(width: 130)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    Color.white.opacity(0.16),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8])
                )
        )
        .overlay {
            ShelfItemInteractionView(
                item: item,
                viewModel: viewModel,
                dragPreview: {
                    DragPreviewView(
                        thumbnail: viewModel.thumbnail ?? viewModel.icon,
                        displayName: viewModel.displayName
                    )
                },
                onPrimaryClick: { event, _ in
                    if event.clickCount == 2 { ShelfActionService.open(item) }
                },
                onContextClick: { _, _ in }
            )
        }
        .task(id: item.id) {
            await viewModel.loadThumbnail()
        }
        .onChange(of: item) { _, newItem in
            viewModel.update(item: newItem)
        }
    }
}

struct MusicSliderView: View {
    @Binding var sliderValue: Double
    @Binding var duration: Double
    @Binding var lastDragged: Date
    var color: NSColor
    @Binding var dragging: Bool
    let currentDate: Date
    let timestampDate: Date
    let elapsedTime: Double
    let playbackRate: Double
    let isPlaying: Bool
    var onValueChange: (Double) -> Void

    // Ported from Atoll (GPL-3.0, itself a Notchyard fork) so the
    // trailing timestamp can count down instead of showing the duration.
    var trailingLabel: TrailingLabel = .duration

    enum TrailingLabel {
        case duration
        /// Counts down: "-2:56".
        case remaining
    }

    @Default(.enableWavySlider) private var enableWavySlider

    private var resolvedColor: Color {
        switch Defaults[.sliderColor] {
        case .albumArt:
            return Color(nsColor: color).ensureMinimumBrightness(factor: 0.8)
        case .accent:
            return .effectiveAccent
        case .white:
            return .white
        }
    }

    var body: some View {
        VStack {
            sliderCore
                .frame(height: sliderFrameHeight, alignment: .center)

            HStack {
                Text(timeString(from: sliderValue))
                Spacer()
                Text(trailingTimeText)
            }
            .fontWeight(.medium)
            .foregroundColor(timeLabelColor)
            .font(.caption)
        }
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: currentDate) {
           guard !dragging, timestampDate.timeIntervalSince(lastDragged) > -1 else { return }
            sliderValue = MusicManager.shared.estimatedPlaybackPosition(at: currentDate)
        }
    }

    @ViewBuilder
    private var sliderCore: some View {
        if enableWavySlider {
            WavySlider(
                value: $sliderValue,
                range: 0...duration,
                color: resolvedColor,
                dragging: $dragging,
                lastDragged: $lastDragged,
                isPlaying: isPlaying,
                onValueChange: onValueChange
            )
        } else {
            CustomSlider(
                value: $sliderValue,
                range: 0...duration,
                color: resolvedColor,
                dragging: $dragging,
                lastDragged: $lastDragged,
                onValueChange: onValueChange
            )
        }
    }

    private var timeLabelColor: Color {
        Defaults[.playerColorTinting]
            ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.6) : .gray
    }

    private var trailingTimeText: String {
        switch trailingLabel {
        case .duration:
            return timeString(from: duration)
        case .remaining:
            return "-" + timeString(from: max(duration - sliderValue, 0))
        }
    }

    private var sliderFrameHeight: CGFloat {
        enableWavySlider ? 12 : 10
    }

    func timeString(from seconds: Double) -> String {
        guard seconds.isFinite else { return "--:--" }
        let totalMinutes = Int(seconds) / 60
        let remainingSeconds = Int(seconds) % 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        } else {
            return String(format: "%d:%02d", minutes, remainingSeconds)
        }
    }
}

struct CustomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var color: Color = .white
    @Binding var dragging: Bool
    @Binding var lastDragged: Date
    var onValueChange: ((Double) -> Void)?
    var onDragChange: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = CGFloat(dragging ? 9 : 5)
            let rangeSpan = range.upperBound - range.lowerBound

            let progress = rangeSpan == .zero ? 0 : (value - range.lowerBound) / rangeSpan
            let filledTrackWidth = min(max(progress, 0), 1) * width

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.gray.opacity(0.3))
                    .frame(height: height)

                Rectangle()
                    .fill(color)
                    .frame(width: filledTrackWidth, height: height)
            }
            .cornerRadius(height / 2)
            .frame(height: 10)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        withAnimation {
                            dragging = true
                        }
                        let newValue = range.lowerBound + Double(gesture.location.x / width) * rangeSpan
                        value = min(max(newValue, range.lowerBound), range.upperBound)
                        onDragChange?(value)
                    }
                    .onEnded { _ in
                        onValueChange?(value)
                        dragging = false
                        lastDragged = Date()
                    }
            )
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dragging)
        }
    }
}
