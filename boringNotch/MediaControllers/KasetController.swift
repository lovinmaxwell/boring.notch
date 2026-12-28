//
//  KasetController.swift
//  boringNotch
//
//  AppleScript-based controller for Kaset (https://github.com/sozercan/kaset),
//  a native macOS YouTube Music client. Modeled on AppleMusicController /
//  SpotifyController: it reads and controls Kaset through its AppleScript suite
//  (`get player info`, transport commands, `like track`). Favourite is supported
//  because Kaset exposes per-track like state, just like Apple Music's `favorited`.
//
//  Kaset's bundle id and AppleScript dictionary are fixed, so no configuration is
//  required. State is refreshed on a short poll and, when available, on Kaset's
//  `com.sertacozercan.Kaset.playerInfo` distributed notification.
//

import AppKit
import Combine
import Foundation
import ImageIO

@MainActor
final class KasetController: MediaControllerProtocol {
    // MARK: - Properties
    @Published private var playbackState = PlaybackState(
        bundleIdentifier: MediaAppBundleID.kaset
    )

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    var supportsVolumeControl: Bool { true }
    var supportsFavorite: Bool { true }

    private static let appName = "Kaset"
    private static let changeNotification = "com.sertacozercan.Kaset.playerInfo"
    private static let pollInterval: Duration = .seconds(2)
    private static let commandUpdateDelay: Duration = .milliseconds(150)
    /// Apple Event timeout for every script sent to Kaset. Kept below AppleScriptHelper's own
    /// timeout so a hung Kaset releases the blocked thread instead of holding it for the
    /// default ~2 minute Apple Event timeout while polling continues.
    private static let appleEventTimeoutSeconds = 3

    private var notificationTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var artworkFetchTask: Task<Void, Never>?
    /// True while a `get player info` call is outstanding, so polls never stack up.
    private var isFetchingPlayerInfo = false
    /// Identity (videoId, else artworkURL) of the track whose cover is loaded or in flight — so
    /// repeated polls don't refetch. Reset on track change / failure so the cover can (re)load.
    private var lastArtworkKey: String?

    // MARK: - Initialization
    init() {
        setupPlaybackStateChangeObserver()
        startPolling()
        Task {
            if isActive() {
                await updatePlaybackInfo()
            }
        }
    }

    deinit {
        notificationTask?.cancel()
        pollTask?.cancel()
        artworkFetchTask?.cancel()
    }

    private func setupPlaybackStateChangeObserver() {
        notificationTask = Task { @Sendable [weak self] in
            for await _ in AppleScriptControllerSupport.playerInfoNotifications(named: KasetController.changeNotification) {
                await self?.updatePlaybackInfo()
            }
        }
    }

    private func startPolling() {
        // Kaset is sandboxed; its distributed notification may not be delivered on
        // every system, so poll as a reliable baseline (the notification just makes
        // updates snappier when it does arrive). updatePlaybackInfo also clears the
        // state when Kaset is not running, which is how quitting is noticed.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: KasetController.pollInterval)
                guard !Task.isCancelled else { return }
                await self?.updatePlaybackInfo()
            }
        }
    }

    // MARK: - Protocol Implementation
    func play() async { await executeCommand("play") }
    func pause() async { await executeCommand("pause") }
    func togglePlay() async { await executeCommand("playpause") }
    func nextTrack() async { await executeCommand("next track") }
    func previousTrack() async { await executeCommand("previous track") }

    func seek(to time: Double) async {
        await executeAndRefresh("seek \(time)")
    }

    func toggleShuffle() async {
        await executeAndRefresh("toggle shuffle")
    }

    func toggleRepeat() async {
        await executeAndRefresh("cycle repeat")
    }

    func setVolume(_ level: Double) async {
        let percentage = Int((max(0.0, min(1.0, level)) * 100).rounded())
        await executeAndRefresh("set volume \(percentage)")
    }

    func setFavorite(_ favorite: Bool) async {
        // Kaset's `like track` toggles; only send it when the state actually flips.
        guard favorite != playbackState.isFavorite else { return }
        await executeAndRefresh("like track")
    }

    func isActive() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == MediaAppBundleID.kaset
        }
    }

    func updatePlaybackInfo() async {
        guard isActive() else {
            // Kaset isn't running; clear any stale track so the notch doesn't keep
            // showing a phantom Kaset song after the app quits.
            resetPlaybackState()
            return
        }
        guard !isFetchingPlayerInfo else { return }
        isFetchingPlayerInfo = true
        defer { isFetchingPlayerInfo = false }

        guard let descriptor = try? await AppleScriptHelper.execute(Self.script("get player info")),
              let json = descriptor.stringValue,
              let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return }
        applyPlayerInfo(object)
    }

    // MARK: - Private Methods

    private func applyPlayerInfo(_ object: [String: Any]) {
        var state = playbackState

        let track = object["currentTrack"] as? [String: Any]
        let newTitle = (track?["name"] as? String) ?? "Not Playing"
        let newArtist = (track?["artist"] as? String) ?? ""
        let newAlbum = (track?["album"] as? String) ?? ""
        // `state` is copied from the previous `playbackState`, so a track change must not carry
        // the old track's cover into the new track's published state.
        let trackChanged = newTitle != playbackState.title
            || newArtist != playbackState.artist
            || newAlbum != playbackState.album

        state.isPlaying = (object["isPlaying"] as? Bool) ?? false
        state.title = newTitle
        state.artist = newArtist
        state.album = newAlbum
        state.currentTime = Self.double(object["position"]) ?? 0
        state.duration = Self.double(object["duration"]) ?? Self.double(track?["duration"]) ?? 0
        state.playbackRate = 1
        state.isShuffled = (object["shuffling"] as? Bool) ?? false
        state.repeatMode = Self.repeatMode(object["repeating"] as? String)
        if let volume = Self.double(object["volume"]) { state.volume = volume / 100.0 }
        state.isFavorite = (object["likeStatus"] as? String) == "liked"
        state.lastUpdated = Date()

        if trackChanged {
            // MusicManager gates its "content changed" bookkeeping on the artwork, so a stale
            // cover would re-fire the sneak peek and flip animation on every poll until fresh art
            // arrives. Clearing lets it settle (app icon shows until the real cover loads).
            state.artwork = nil
            lastArtworkKey = nil
        }

        if state != playbackState {
            playbackState = state
        }

        fetchArtworkIfNeeded(
            artworkURL: track?["artworkURL"] as? String,
            videoId: track?["videoId"] as? String
        )
    }

    private func fetchArtworkIfNeeded(artworkURL: String?, videoId: String?) {
        // Kaset's `get player info` usually reports a useless artworkURL (the YouTube Music
        // homepage), but always gives a videoId. Derive the cover from YouTube's thumbnail
        // endpoint in that case; prefer a real image artworkURL when Kaset does provide one.
        guard let key = videoId ?? artworkURL, !key.isEmpty, key != lastArtworkKey else { return }
        let candidates = Self.artworkCandidateURLs(artworkURL: artworkURL, videoId: videoId)
        guard !candidates.isEmpty else { return }
        // Mark in-flight so repeated polls don't restart a healthy fetch.
        lastArtworkKey = key
        artworkFetchTask?.cancel()
        artworkFetchTask = Task { [weak self] in
            for url in candidates {
                guard !Task.isCancelled else { return }
                guard let data = try? await ImageService.shared.fetchImageData(from: url),
                      let square = await Self.squareJPEGData(from: data) else { continue }
                guard !Task.isCancelled, let self, self.lastArtworkKey == key else { return }
                self.playbackState.artwork = square
                return
            }
            // No candidate produced a valid image — forget the key so the next poll retries
            // instead of sticking on the app-icon fallback.
            guard let self, self.lastArtworkKey == key else { return }
            self.lastArtworkKey = nil
        }
    }

    /// Ordered cover URLs to try: a genuine image artworkURL first (Kaset rarely provides one),
    /// then YouTube thumbnails derived from the videoId. The homepage/app-internal URL Kaset
    /// usually reports is filtered out.
    private static func artworkCandidateURLs(artworkURL: String?, videoId: String?) -> [URL] {
        var urls: [URL] = []
        if let artworkURL, !artworkURL.isEmpty,
           let url = URL(string: artworkURL),
           let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
           let host = url.host, host != "music.youtube.com" {
            urls.append(url)
        }
        if let videoId, !videoId.isEmpty,
           let encoded = videoId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            for name in ["maxresdefault", "hqdefault"] {
                if let url = URL(string: "https://i.ytimg.com/vi/\(encoded)/\(name).jpg") {
                    urls.append(url)
                }
            }
        }
        return urls
    }

    /// Decode `data`, center-crop to a square, and re-encode as JPEG off the main actor. Returns
    /// nil if the bytes aren't a decodable image (doubles as validation). YouTube thumbnails are
    /// 16:9/4:3; the notch shows cover art with `.fit`, so a square keeps it from rendering as a
    /// wide strip.
    private nonisolated static func squareJPEGData(from data: Data) async -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        let side = min(width, height)
        let cropRect = CGRect(
            x: (width - side) / 2, y: (height - side) / 2, width: side, height: side
        )
        guard let cropped = cgImage.cropping(to: cropRect) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cropped)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    private func resetPlaybackState() {
        artworkFetchTask?.cancel()
        lastArtworkKey = nil
        let cleared = PlaybackState(bundleIdentifier: MediaAppBundleID.kaset, isPlaying: false)
        if cleared != playbackState {
            playbackState = cleared
        }
    }

    private static func script(_ command: String) -> String {
        """
        with timeout of \(appleEventTimeoutSeconds) seconds
            tell application "\(appName)" to \(command)
        end timeout
        """
    }

    private func executeCommand(_ command: String) async {
        try? await AppleScriptHelper.executeVoid(Self.script(command))
    }

    private func executeAndRefresh(_ command: String) async {
        await executeCommand(command)
        try? await Task.sleep(for: Self.commandUpdateDelay)
        await updatePlaybackInfo()
    }

    private static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func repeatMode(_ value: String?) -> RepeatMode {
        switch value {
        case "all": .all
        case "one": .one
        default: .off
        }
    }
}
