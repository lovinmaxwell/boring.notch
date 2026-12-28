//
//  NowPlayingController.swift
//  boringNotch
//
//  Created by Alexander on 2025-03-29.
//

import AppKit
import Combine
import Foundation

@MainActor
final class NowPlayingController: NowPlayingRuntimeControlling {
    func updatePlaybackInfo() async {
        await refreshScriptedModes()
    }

    // MARK: - Properties
    @Published private(set) var playbackState: PlaybackState = .init(
        bundleIdentifier: MediaAppBundleID.appleMusic
    )

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    var supportsVolumeControl: Bool {
        let bundleID = playbackState.bundleIdentifier
        return bundleID == MediaAppBundleID.appleMusic || bundleID == MediaAppBundleID.spotify
    }

    var supportsFavorite: Bool {
        scriptablePlayer?.supportsFavorite == true
            || nativeFavoriteSnapshot?.supports(NowPlayingFavoriteContext(playbackState)) == true
    }

    /// Set while the now playing app takes shuffle, repeat and favorite over AppleScript.
    private var scriptablePlayer: ScriptablePlayer? {
        ScriptablePlayer(bundleIdentifier: playbackState.bundleIdentifier)
    }

    func setFavorite(_ favorite: Bool) async {
        if let player = scriptablePlayer, player.supportsFavorite {
            playbackState.isFavorite = favorite
            await sendModeCommand(player.favoriteCommand(favorite), to: player)
            return
        }
        guard supportsFavorite,
              let pointer = CFBundleGetDataPointerForName(mediaRemoteBundle, "kMRMediaRemoteOptionIsNegative" as CFString)
        else { return }
        let key = pointer.assumingMemoryBound(to: CFString.self).pointee as String
        // Show the new state now; the player's next command list confirms or corrects it.
        nativeFavoriteSnapshot = NowPlayingFavoriteSnapshot(
            bundleIdentifier: playbackState.bundleIdentifier, enabled: true, active: favorite)
        playbackState.isFavorite = favorite
        MRMediaRemoteSendCommandFunction(21, [key: !favorite] as NSDictionary)
    }

    // MARK: - Media Remote Functions
    private let mediaRemoteBundle: CFBundle
    private let MRMediaRemoteSendCommandFunction: @convention(c) (Int, AnyObject?) -> Void
    private let MRMediaRemoteSetElapsedTimeFunction: @convention(c) (Double) -> Void
    private let MRMediaRemoteSetShuffleModeFunction: @convention(c) (Int) -> Void
    private let MRMediaRemoteSetRepeatModeFunction: @convention(c) (Int) -> Void
    private let adapterScriptURL: URL
    private let adapterFrameworkPath: String

    let runtimeFailures: AsyncStream<Void>
    private let runtimeFailureContinuation: AsyncStream<Void>.Continuation

    private var streamSession: NowPlayingStreamSession?
    private var nativeFavoriteSnapshot: NowPlayingFavoriteSnapshot?
    private var pendingModeCommands = PendingModeCommands()
    private var scriptedModesTask: Task<Void, Never>?

    /// Runs the adapter (the script and arguments that follow it) in this very
    /// process, next to a watcher that stops it once the app is gone. Without
    /// it, the adapter outlived an app that was killed (Xcode's Stop button,
    /// Force Quit, a crash) and kept running with launchd as its parent.
    ///
    /// The watcher waits for end-of-file on stdin: the app holds the only write
    /// end of that pipe, and the system closes it however the app ends. Killing
    /// this process still stops the adapter at once, and the adapter's exit
    /// status is this process's own. Without a pipe on stdin, nothing is watched.
    private static let adapterWatcher = """
        my $adapter = $$;
        my $watcher = fork() // die "fork: $!";
        if ($watcher == 0) {
            exit 0 unless -p STDIN;
            open(STDOUT, ">", "/dev/null");
            my $rin = "";
            vec($rin, fileno(STDIN), 1) = 1;
            while (getppid() == $adapter) {
                next unless select(my $rout = $rin, undef, undef, 1) > 0;
                my $read = sysread(STDIN, my $buffer, 64);
                next unless defined $read && $read == 0;
                kill "TERM", $adapter;
                sleep 1;
                kill "KILL", $adapter;
                last;
            }
            exit 0;
        }
        exec($^X, @ARGV) or die "exec: $!";
        """

    // MARK: - Initialization
    init() throws {
        let resources = try NowPlayingResources.load()

        guard
            let bundle = CFBundleCreate(
                kCFAllocatorDefault,
                NSURL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework")),
            let MRMediaRemoteSendCommandPointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSendCommand" as CFString),
            let MRMediaRemoteSetElapsedTimePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetElapsedTime" as CFString),
            let MRMediaRemoteSetShuffleModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetShuffleMode" as CFString),
            let MRMediaRemoteSetRepeatModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetRepeatMode" as CFString)
        else {
            throw NowPlayingError.unavailable
        }

        mediaRemoteBundle = bundle
        MRMediaRemoteSendCommandFunction = unsafeBitCast(
            MRMediaRemoteSendCommandPointer, to: (@convention(c) (Int, AnyObject?) -> Void).self)
        MRMediaRemoteSetElapsedTimeFunction = unsafeBitCast(
            MRMediaRemoteSetElapsedTimePointer, to: (@convention(c) (Double) -> Void).self)
        MRMediaRemoteSetShuffleModeFunction = unsafeBitCast(
            MRMediaRemoteSetShuffleModePointer, to: (@convention(c) (Int) -> Void).self)
        MRMediaRemoteSetRepeatModeFunction = unsafeBitCast(
            MRMediaRemoteSetRepeatModePointer, to: (@convention(c) (Int) -> Void).self)
        adapterScriptURL = resources.adapterScriptURL
        adapterFrameworkPath = resources.adapterFrameworkPath

        let runtimeFailureChannel = AsyncStream.makeStream(of: Void.self)
        runtimeFailures = runtimeFailureChannel.stream
        runtimeFailureContinuation = runtimeFailureChannel.continuation
    }

    deinit {
        scriptedModesTask?.cancel()
        if let streamSession {
            Task { @MainActor in
                streamSession.stop()
            }
        }
        runtimeFailureContinuation.finish()
    }

    // MARK: - Protocol Implementation
    func play() async {
        MRMediaRemoteSendCommandFunction(0, nil)
    }

    func pause() async {
        MRMediaRemoteSendCommandFunction(1, nil)
    }

    func togglePlay() async {
        MRMediaRemoteSendCommandFunction(2, nil)
    }

    func nextTrack() async {
        MRMediaRemoteSendCommandFunction(4, nil)
    }

    func previousTrack() async {
        MRMediaRemoteSendCommandFunction(5, nil)
    }

    func seek(to time: Double) async {
        MRMediaRemoteSetElapsedTimeFunction(time)
    }

    func isActive() -> Bool {
        return true
    }

    func toggleShuffle() async {
        let shuffled = !playbackState.isShuffled
        playbackState.isShuffled = shuffled
        if let player = scriptablePlayer {
            await sendModeCommand(player.shuffleCommand(shuffled), to: player)
        } else {
            // MediaRemote shuffle modes: 1 off, 3 songs.
            MRMediaRemoteSetShuffleModeFunction(shuffled ? 3 : 1)
        }
    }

    func toggleRepeat() async {
        let player = scriptablePlayer
        let mode = player?.repeatMode(after: playbackState.repeatMode) ?? playbackState.repeatMode.next
        playbackState.repeatMode = mode
        if let player {
            await sendModeCommand(player.repeatCommand(mode), to: player)
        } else {
            // RepeatMode's raw values are MediaRemote's: 1 off, 2 one, 3 all.
            MRMediaRemoteSetRepeatModeFunction(mode.rawValue)
        }
    }

    /// The UI already shows the new value; the player is read back once the last of a
    /// burst of commands has had time to apply.
    private func sendModeCommand(_ command: String, to player: ScriptablePlayer) async {
        guard player.isRunning else { return }
        pendingModeCommands.begin()
        await player.send(command)
        try? await Task.sleep(for: .milliseconds(150))
        if pendingModeCommands.end() {
            await refreshScriptedModes()
        }
    }

    func setVolume(_ level: Double) async {
        // MediaRemote framework doesn't provide direct volume control for the active audio session
        // As a workaround, try to control the currently active music app directly
        let clampedLevel = max(0.0, min(1.0, level))
        let volumePercentage = Int(clampedLevel * 100)

        let bundleID = playbackState.bundleIdentifier
        if !bundleID.isEmpty {
            if bundleID == MediaAppBundleID.appleMusic {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.appleMusic)
                if !runningApps.isEmpty {
                    let script = "tell application \"Music\" to set sound volume to \(volumePercentage)"
                    try? await AppleScriptHelper.executeVoid(script)
                }
            } else if bundleID == MediaAppBundleID.spotify {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.spotify)
                if !runningApps.isEmpty {
                    let script = "tell application \"Spotify\" to set sound volume to \(volumePercentage)"
                    try? await AppleScriptHelper.executeVoid(script)
                }
            }
        }

        playbackState.volume = clampedLevel
    }

    // MARK: - Runtime Stream Lifecycle
    func startRuntimeStream() {
        guard streamSession == nil else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", Self.adapterWatcher, adapterScriptURL.path, adapterFrameworkPath, "stream"]
        // Held open by the app: the watcher stops the adapter when it closes.
        process.standardInput = Pipe()

        let session = NowPlayingStreamSession(
            process: process,
            onUpdate: { [weak self] update in
                await self?.handleAdapterUpdate(update)
            },
            onFailure: { [weak self] in
                guard let self else { return }
                self.streamSession = nil
                self.runtimeFailureContinuation.yield()
            }
        )
        streamSession = session
        session.start()
    }

    func stopRuntimeStream() {
        let session = streamSession
        streamSession = nil
        session?.stop()
    }

    // MARK: - Update Methods
    private func handleAdapterUpdate(_ update: NowPlayingUpdate) async {
        let payload = update.payload
        let diff = update.diff ?? false

        var newPlaybackState = PlaybackState(bundleIdentifier: playbackState.bundleIdentifier)
        let resolvedBundleIdentifier = (
            payload.parentApplicationBundleIdentifier ??
            payload.bundleIdentifier ??
            (diff ? self.playbackState.bundleIdentifier : "")
        )
        let captureBundleFallbackIdentifiers: [String]
        if diff {
            captureBundleFallbackIdentifiers =
                resolvedBundleIdentifier != self.playbackState.bundleIdentifier
                ? [resolvedBundleIdentifier]
                : self.playbackState.effectiveAudioCaptureBundleIdentifiers
        } else {
            captureBundleFallbackIdentifiers = [resolvedBundleIdentifier]
        }
        let captureBundleIdentifiers = Self.audioCaptureBundleIdentifiers(
            sourceBundleIdentifier: payload.bundleIdentifier,
            fallbackBundleIdentifiers: captureBundleFallbackIdentifiers
        )

        newPlaybackState.title = payload.title ?? (diff ? self.playbackState.title : "")
        newPlaybackState.artist = payload.artist ?? (diff ? self.playbackState.artist : "")
        newPlaybackState.album = payload.album ?? (diff ? self.playbackState.album : "")
        newPlaybackState.duration = payload.duration ?? (diff ? self.playbackState.duration : 0)

        newPlaybackState.updatePosition(from: payload, isDiff: diff, previous: self.playbackState)

        let bundleChanged = resolvedBundleIdentifier != self.playbackState.bundleIdentifier
        let scriptablePlayer = ScriptablePlayer(bundleIdentifier: resolvedBundleIdentifier)
        let modes = NowPlayingModes.resolve(
            shuffleMode: payload.shuffleMode,
            repeatMode: payload.repeatMode,
            isDiff: diff,
            bundleChanged: bundleChanged,
            scriptable: scriptablePlayer != nil,
            previous: self.playbackState
        )
        newPlaybackState.isShuffled = modes.isShuffled
        newPlaybackState.repeatMode = modes.repeatMode

        if let artworkDataString = payload.artworkData {
            newPlaybackState.artwork = Data(
                base64Encoded: artworkDataString.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } else if !diff {
            newPlaybackState.artwork = nil
        } else {
            newPlaybackState.artwork = self.playbackState.artwork
        }

        newPlaybackState.playbackRate = payload.playbackRate ?? (diff ? self.playbackState.playbackRate : 1.0)
        newPlaybackState.isPlaying = payload.playing ?? (diff ? self.playbackState.isPlaying : false)
        newPlaybackState.bundleIdentifier = resolvedBundleIdentifier
        newPlaybackState.audioCaptureBundleIdentifiers = captureBundleIdentifiers

        newPlaybackState.volume = payload.volume ?? (diff ? self.playbackState.volume : 0.5)

        let sameItem = NowPlayingFavoriteContext(newPlaybackState) == NowPlayingFavoriteContext(playbackState)
        if sameItem {
            newPlaybackState.isFavorite = playbackState.isFavorite
        }
        if scriptablePlayer?.supportsFavorite != true {
            let snapshot = NowPlayingFavoriteSnapshot.merging(
                bundleIdentifier: resolvedBundleIdentifier,
                enabled: payload.likeCommandEnabled,
                active: payload.likeCommandActive,
                previous: nativeFavoriteSnapshot,
                preserving: diff && sameItem
            )
            nativeFavoriteSnapshot = snapshot
            newPlaybackState.isFavorite = snapshot.enabled && snapshot.active
        } else {
            nativeFavoriteSnapshot = nil
        }
        self.playbackState = newPlaybackState

        // Scriptable players' modes are read from the player itself: on a new track, and
        // whenever MediaRemote hints that they changed.
        if scriptablePlayer != nil, !sameItem || payload.shuffleMode != nil || payload.repeatMode != nil {
            scriptedModesTask?.cancel()
            scriptedModesTask = Task { [weak self] in
                await self?.refreshScriptedModes()
            }
        }
    }

    /// Reads shuffle, repeat and (for Music) favorite from a scriptable now playing app.
    private func refreshScriptedModes() async {
        guard let player = scriptablePlayer, player.isRunning,
              let result = try? await AppleScriptHelper.execute(player.modesScript),
              !Task.isCancelled, player == scriptablePlayer, !pendingModeCommands.isActive
        else { return }
        var updated = playbackState
        player.applyModes(result, to: &updated)
        if updated != playbackState {
            playbackState = updated
        }
    }
}

/// Shuffle and repeat to publish for a Now Playing adapter update.
enum NowPlayingModes {
    static func resolve(
        shuffleMode: Int?,
        repeatMode: Int?,
        isDiff: Bool,
        bundleChanged: Bool,
        scriptable: Bool,
        previous: PlaybackState
    ) -> (isShuffled: Bool, repeatMode: RepeatMode) {
        if scriptable {
            // The player's own scripting interface is read right after this update; until
            // then keep what is shown. MediaRemote's values for these apps aren't trusted.
            return bundleChanged ? (false, .off) : (previous.isShuffled, previous.repeatMode)
        }
        let isShuffled: Bool
        if let shuffleMode {
            isShuffled = shuffleMode != 1
        } else if !isDiff && bundleChanged {
            isShuffled = false
        } else {
            isShuffled = previous.isShuffled
        }
        let mode: RepeatMode
        if let repeatMode {
            mode = RepeatMode(rawValue: repeatMode) ?? .off
        } else if !isDiff && bundleChanged {
            mode = .off
        } else {
            mode = previous.repeatMode
        }
        return (isShuffled, mode)
    }
}

private extension NowPlayingController {
    static func audioCaptureBundleIdentifiers(
        sourceBundleIdentifier: String?,
        fallbackBundleIdentifiers: [String]
    ) -> [String] {
        let preferred = sourceBundleIdentifier.map { [$0] } ?? fallbackBundleIdentifiers
        return preferred.normalizedBundleIdentifiers
    }
}
