//
//  SpotifyController.swift
//  boringNotch
//
//  Created by Alexander on 2025-03-29.
//

import Foundation
import Combine
import SwiftUI

@MainActor
final class SpotifyController: MediaControllerProtocol {
    /// Spotify offers no way to like a track: its scripting dictionary only has
    /// a read-only `starred` flag, and it publishes no like command to Now Playing.
    func setFavorite(_ favorite: Bool) async {}

    // MARK: - Properties
    @Published private var playbackState: PlaybackState = PlaybackState(
        bundleIdentifier: MediaAppBundleID.spotify
    )

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    var channelPolicy: MediaChannelPolicy {
        .init(playPause: .supported, previous: .supported, next: .supported, seek: .supported,
              shuffle: .supported, repeatMode: .supported, favorite: .disabled, volume: .supported)
    }

    private var notificationTask: Task<Void, Never>?
    private var pendingModeCommands = PendingModeCommands()

    // Constant for time between command and update
    private let commandUpdateDelay: Duration = .milliseconds(150)

    private var lastArtworkURL: String?
    private var artworkFetchTask: Task<Void, Never>?

    init() {
        setupPlaybackStateChangeObserver()
        Task {
            if isActive() {
                await updatePlaybackInfo()
            }
        }
    }

    private func setupPlaybackStateChangeObserver() {
        notificationTask = Task { @Sendable [weak self] in
            for await _ in AppleScriptControllerSupport.playerInfoNotifications(named: "com.spotify.client.PlaybackStateChanged") {
                await self?.updatePlaybackInfo()
            }
        }
    }

    deinit {
        notificationTask?.cancel()
        artworkFetchTask?.cancel()
    }

    // MARK: - Protocol Implementation
    func play() async { await executeCommand("play") }
    func pause() async { await executeCommand("pause") }
    func togglePlay() async { await executeCommand("playpause") }
    func nextTrack() async { await executeCommand("next track") }
    func previousTrack() async { await executeCommand("previous track") }

    func seek(to time: Double) async {
        await executeAndRefresh("set player position to \(time)")
    }

    func toggleShuffle() async {
        let shuffled = !playbackState.isShuffled
        playbackState.isShuffled = shuffled
        await sendModeCommand(ScriptablePlayer.spotify.shuffleCommand(shuffled))
    }

    /// Spotify's scripting interface only switches repeat on or off; see `ScriptablePlayer`.
    func toggleRepeat() async {
        let mode = ScriptablePlayer.spotify.repeatMode(after: playbackState.repeatMode)
        playbackState.repeatMode = mode
        await sendModeCommand(ScriptablePlayer.spotify.repeatCommand(mode))
    }

    func setVolume(_ level: Double) async {
        let clampedLevel = max(0.0, min(1.0, level))
        let volumePercentage = Int(clampedLevel * 100)
        await executeCommand("set sound volume to \(volumePercentage)")
        try? await Task.sleep(for: commandUpdateDelay)
        await updatePlaybackInfo()
    }

    func isActive() -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == playbackState.bundleIdentifier }
    }

    func updatePlaybackInfo() async {
        guard let descriptor = try? await fetchPlaybackInfoAsync() else { return }
        guard descriptor.numberOfItems >= 10 else { return }

        let isPlaying = descriptor.atIndex(1)?.booleanValue ?? false
        let currentTrack = descriptor.atIndex(2)?.stringValue ?? "Unknown"
        let currentTrackArtist = descriptor.atIndex(3)?.stringValue ?? "Unknown"
        let currentTrackAlbum = descriptor.atIndex(4)?.stringValue ?? "Unknown"
        let currentTime = descriptor.atIndex(5)?.doubleValue ?? 0
        let duration = (descriptor.atIndex(6)?.doubleValue ?? 0)/1000
        // A mode Spotify couldn't report keeps its last known value instead of reading as off.
        let isShuffled = descriptor.atIndex(7)?.optionalBooleanValue ?? playbackState.isShuffled
        let repeatMode = descriptor.atIndex(8)?.optionalBooleanValue.map { $0 ? RepeatMode.all : .off }
            ?? playbackState.repeatMode
        let volumePercentage = descriptor.atIndex(9)?.int32Value ?? 50
        let artworkURL = descriptor.atIndex(10)?.stringValue ?? ""

        var state = PlaybackState(
            bundleIdentifier: MediaAppBundleID.spotify,
            isPlaying: isPlaying,
            title: currentTrack,
            artist: currentTrackArtist,
            album: currentTrackAlbum,
            currentTime: currentTime,
            duration: duration,
            playbackRate: 1,
            isShuffled: isShuffled,
            repeatMode: repeatMode,
            lastUpdated: Date(),
            artwork: nil,
            volume: Double(volumePercentage) / 100.0
        )

        if artworkURL == lastArtworkURL, let existingArtwork = self.playbackState.artwork {
            state.artwork = existingArtwork
        }
        if pendingModeCommands.isActive {
            state.keepModes(of: playbackState)
        }

        playbackState = state

        if !artworkURL.isEmpty, let url = URL(string: artworkURL) {
            guard artworkURL != lastArtworkURL || state.artwork == nil else { return }
            artworkFetchTask?.cancel()

            artworkFetchTask = Task {
                do {
                    let data = try await ImageService.shared.fetchImageData(from: url)

                    await MainActor.run { [weak self] in
                        // A newer track cancels this fetch. Otherwise merge into the current
                        // state: a snapshot taken before the fetch would undo a shuffle or
                        // repeat change made while it ran.
                        guard let self = self, !Task.isCancelled else { return }
                        var updatedState = self.playbackState
                        updatedState.artwork = data
                        self.playbackState = updatedState
                        self.lastArtworkURL = artworkURL
                        self.artworkFetchTask = nil
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        self?.artworkFetchTask = nil
                    }
                }
            }
        }
    }

// MARK: - Private Methods

    private func executeCommand(_ command: String) async {
        await AppleScriptControllerSupport.executeCommand(command, appName: "Spotify")
    }

    /// The UI already shows the new value; the player is read back once the last of a
    /// burst of commands has had time to apply.
    private func sendModeCommand(_ command: String) async {
        pendingModeCommands.begin()
        await executeCommand(command)
        try? await Task.sleep(for: commandUpdateDelay)
        if pendingModeCommands.end() {
            await updatePlaybackInfo()
        }
    }

    private func executeAndRefresh(_ command: String) async {
        await executeCommand(command)
        try? await Task.sleep(for: commandUpdateDelay)
        await updatePlaybackInfo()
    }

    private func fetchPlaybackInfoAsync() async throws -> NSAppleEventDescriptor? {
        let script = """
        tell application "Spotify"
            set isRunning to true
            set shuffleState to missing value
            set repeatState to missing value
            set currentVolume to 50
            try
                set shuffleState to shuffling
            end try
            try
                set repeatState to repeating
            end try
            try
                set currentVolume to sound volume
            end try
            try
                set playerState to player state is playing
                set currentTrackName to name of current track
                set currentTrackArtist to artist of current track
                set currentTrackAlbum to album of current track
                set trackPosition to player position
                set trackDuration to duration of current track
                set artworkURL to artwork url of current track
                return {playerState, currentTrackName, currentTrackArtist, currentTrackAlbum, trackPosition, trackDuration, shuffleState, repeatState, currentVolume, artworkURL}
            on error
                return {false, "Unknown", "Unknown", "Unknown", 0, 0, shuffleState, repeatState, currentVolume, ""}
            end try
        end tell
        """

        return try await AppleScriptHelper.execute(script)
    }
}
