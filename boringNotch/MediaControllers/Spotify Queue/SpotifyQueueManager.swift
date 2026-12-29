//
//  SpotifyQueueManager.swift
//  boringNotch
//
//  Spotify "up next" queue for the music player's Queue control. Uses the
//  Spotify Web API, independently of which media source drives the notch;
//  playback controls keep using the active media controller.
//

import Combine
import Defaults
import Foundation

@MainActor
final class SpotifyQueueManager: ObservableObject {
    static let shared = SpotifyQueueManager()

    @Published private(set) var authState: SpotifyQueueAuthState = .unauthenticated
    @Published private(set) var items: [SpotifyQueueItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let api = SpotifyAPIClient()
    private let commandUpdateDelay: Duration = .milliseconds(150)
    private var authorizationTask: Task<Void, Never>?

    private init() {}

    var isConfigured: Bool { SpotifyConfig.isConfigured }

    func syncAuthState() async {
        guard authState != .authenticating else { return }
        if await SpotifyAuthManager.shared.isAuthenticated {
            authState = .authenticated
        } else if isConfigured {
            authState = .unauthenticated
        } else {
            authState = .failed(SpotifyAPIError.notConfigured.localizedDescription)
        }
    }

    /// Starts the browser sign-in; the loopback callback listener lives only until it ends.
    func connect() {
        guard isConfigured else {
            authState = .failed(SpotifyAPIError.notConfigured.localizedDescription)
            return
        }
        authorizationTask?.cancel()
        authState = .authenticating
        errorMessage = nil

        authorizationTask = Task { [weak self] in
            do {
                try await SpotifyAuthManager.shared.beginAuthorization()
                guard let self, !Task.isCancelled else { return }
                self.authorizationTask = nil
                self.authState = .authenticated
                await self.refresh()
            } catch {
                // A cancelled sign-in was cancelled by `cancelConnect`, `disconnect` or a new
                // `connect`, which already set the state.
                guard let self, !Task.isCancelled else { return }
                self.authorizationTask = nil
                self.authState = .failed(error.localizedDescription)
            }
        }
    }

    func cancelConnect() {
        authorizationTask?.cancel()
        authorizationTask = nil
        authState = .unauthenticated
    }

    func disconnect() {
        authorizationTask?.cancel()
        authorizationTask = nil
        items = []
        errorMessage = nil
        isLoading = false
        authState = .unauthenticated
        Task { await SpotifyAuthManager.shared.disconnect() }
    }

    func refresh() async {
        guard isConfigured else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let token = try await SpotifyAuthManager.shared.currentAccessToken()
            let response = try await api.fetchQueue(accessToken: token)
            items = reconciled(response.toQueueItems())
            authState = .authenticated
        } catch {
            await handle(error)
        }
    }

    func play(_ item: SpotifyQueueItem) {
        guard item.canPlay else { return }
        errorMessage = nil

        let entries = items.compactMap { queueItem -> (id: String, uri: String)? in
            guard let uri = queueItem.uri, !uri.isEmpty else { return nil }
            return (queueItem.id, uri)
        }
        guard let selectedIndex = entries.firstIndex(where: { $0.id == item.id }) else {
            errorMessage = String(localized: "Queue changed. Refresh and try again.")
            Task { await refresh() }
            return
        }

        // Show the pick right away; the refresh below replaces it with Spotify's queue.
        items = items.map { $0.withCurrentlyPlaying($0.id == item.id) }

        Task {
            do {
                let token = try await SpotifyAuthManager.shared.currentAccessToken()
                try await api.play(uris: entries.map(\.uri), selectedIndex: selectedIndex, accessToken: token)
                try? await Task.sleep(for: commandUpdateDelay)
                MusicManager.shared.forceUpdate()
                await refresh()
            } catch {
                await handle(error)
            }
        }
    }

    private func handle(_ error: Error) async {
        switch error {
        case SpotifyAPIError.notAuthenticated:
            if await SpotifyAuthManager.shared.isAuthenticated {
                authState = .authenticated
                errorMessage = String(localized: "Could not reach Spotify. Try playing a track in Spotify, then refresh.")
            } else {
                authState = .unauthenticated
                items = []
            }
        case SpotifyAPIError.notConfigured:
            authState = .failed(error.localizedDescription)
        default:
            errorMessage = error.localizedDescription
        }
    }

    /// Marks the track the notch is showing as current when Spotify is the playing app,
    /// since the Web API's view of "currently playing" can lag behind the desktop client.
    private func reconciled(_ queue: [SpotifyQueueItem]) -> [SpotifyQueueItem] {
        let music = MusicManager.shared
        guard music.bundleIdentifier == MediaAppBundleID.spotify else { return queue }
        return queue.reconciledWithCurrentPlayback(
            title: music.songTitle,
            subtitle: music.artistName,
            artworkURL: nil
        )
    }
}
