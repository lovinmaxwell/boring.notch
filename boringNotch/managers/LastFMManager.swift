//
//  LastFMManager.swift
//  boringNotch
//
//  Manages last.fm authentication, now-playing updates and scrobbling.
//  MusicManager forwards playback changes here while scrobbling is enabled.
//
//  There is no built-in API account: the user registers their own at
//  https://www.last.fm/api/account and enters the API key and shared secret
//  in Settings. Key, secret and session key are kept in the Keychain.
//

import Defaults
import Foundation

@MainActor
final class LastFMManager: ObservableObject {
    static let shared = LastFMManager()

    private static let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!
    private static let authorizationPage = "https://www.last.fm/api/auth/"

    private enum Account {
        static let apiKey = "apiKey"
        static let apiSecret = "apiSecret"
        static let sessionKey = "sessionKey"
    }

    private let keychain = KeychainStore(feature: "lastfm")

    private(set) var apiKey: String
    private(set) var apiSecret: String
    private var sessionKey: String?

    @Published private(set) var isAuthenticated: Bool
    @Published private(set) var username: String?
    /// The browser page the user approves the pending token on; nil when no sign-in is in progress.
    @Published private(set) var pendingAuthorizationURL: URL?
    private var pendingToken: String?

    private var tracker = LastFMScrobbleTracker()
    private var scrobbleCheckTask: Task<Void, Never>?

    private init() {
        apiKey = keychain.string(for: Account.apiKey) ?? ""
        apiSecret = keychain.string(for: Account.apiSecret) ?? ""
        sessionKey = keychain.string(for: Account.sessionKey)
        username = Defaults[.lastFmUsername]
        isAuthenticated = !apiKey.isEmpty && !apiSecret.isEmpty && !(sessionKey?.isEmpty ?? true)
    }

    private var hasSession: Bool {
        !apiKey.isEmpty && !apiSecret.isEmpty && !(sessionKey?.isEmpty ?? true)
    }

    // MARK: - Authentication

    /// Saves the user's API credentials, requests a token and returns the page where the
    /// user grants this app access to their account.
    func beginAuthorization(apiKey: String, apiSecret: String) async throws -> URL {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = apiSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !secret.isEmpty else { throw LastFMError.missingCredentials }

        try keychain.set(key, for: Account.apiKey)
        try keychain.set(secret, for: Account.apiSecret)
        self.apiKey = key
        self.apiSecret = secret

        let token = try await call(method: "auth.getToken", as: LastFMTokenResponse.self).token
        var components = URLComponents(string: Self.authorizationPage)!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: key),
            URLQueryItem(name: "token", value: token),
        ]
        guard let url = components.url else { throw LastFMError.missingCredentials }
        pendingToken = token
        pendingAuthorizationURL = url
        return url
    }

    /// Exchanges the token the user approved in the browser for a session key.
    func completeAuthorization() async throws {
        guard let token = pendingToken else { throw LastFMError.notAuthorized }
        let session = try await call(
            method: "auth.getSession",
            params: ["token": token],
            as: LastFMSessionResponse.self
        ).session

        try keychain.set(session.key, for: Account.sessionKey)
        sessionKey = session.key
        Defaults[.lastFmUsername] = session.name
        username = session.name
        cancelAuthorization()
        resetTracking()
        isAuthenticated = hasSession
    }

    func cancelAuthorization() {
        pendingToken = nil
        pendingAuthorizationURL = nil
    }

    /// Forgets the session and the API credentials.
    func signOut() {
        for account in [Account.sessionKey, Account.apiKey, Account.apiSecret] {
            do {
                try keychain.remove(account)
            } catch {
                Log.music.error("Could not remove last.fm \(account, privacy: .public) from the Keychain: \(error.localizedDescription, privacy: .public)")
            }
        }
        apiKey = ""
        apiSecret = ""
        clearSession()
    }

    private func clearSession() {
        try? keychain.remove(Account.sessionKey)
        sessionKey = nil
        Defaults[.lastFmUsername] = nil
        username = nil
        cancelAuthorization()
        resetTracking()
        isAuthenticated = false
    }

    // MARK: - Scrobbling

    func handlePlaybackUpdate(_ snapshot: LastFMPlaybackSnapshot) {
        guard isAuthenticated else { return }
        perform(tracker.update(snapshot, at: Date()))
        scheduleScrobbleCheck()
    }

    private func resetTracking() {
        scrobbleCheckTask?.cancel()
        scrobbleCheckTask = nil
        tracker = LastFMScrobbleTracker()
    }

    /// Playback updates only arrive on changes, so a track that keeps playing is checked
    /// again once it should have crossed the scrobble threshold.
    private func scheduleScrobbleCheck() {
        scrobbleCheckTask?.cancel()
        scrobbleCheckTask = nil
        guard let remaining = tracker.timeUntilScrobble(at: Date()) else { return }
        scrobbleCheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining + 0.5))
            guard !Task.isCancelled, let self else { return }
            self.perform(self.tracker.evaluate(at: Date()))
        }
    }

    private func perform(_ actions: [LastFMScrobbleTracker.Action]) {
        guard Defaults[.lastFmEnabled], isAuthenticated else { return }
        for action in actions {
            Task { await send(action) }
        }
    }

    private func send(_ action: LastFMScrobbleTracker.Action) async {
        guard let sessionKey else { return }
        do {
            switch action {
            case .nowPlaying(let track):
                var params = ["sk": sessionKey, "artist": track.artist, "track": track.title]
                if !track.album.isEmpty { params["album"] = track.album }
                if track.duration > 0 { params["duration"] = String(Int(track.duration)) }
                _ = try await call(method: "track.updateNowPlaying", params: params)
            case .scrobble(let track, let startedAt):
                var params = [
                    "sk": sessionKey,
                    "artist[0]": track.artist,
                    "track[0]": track.title,
                    "timestamp[0]": String(Int(startedAt.timeIntervalSince1970)),
                ]
                if !track.album.isEmpty { params["album[0]"] = track.album }
                if track.duration > 0 { params["duration[0]"] = String(Int(track.duration)) }
                _ = try await call(method: "track.scrobble", params: params)
            }
        } catch LastFMError.apiError(let code, _) where code == LastFMError.invalidSessionCode {
            Log.music.notice("last.fm session is no longer valid; signing out of the session")
            clearSession()
        } catch {
            Log.music.error("last.fm request failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Networking

    /// Signed POST to the last.fm web service. Parameters travel in the form body, so the
    /// session key and signature never appear in a URL.
    @discardableResult
    private func call(method: String, params: [String: String] = [:]) async throws -> Data {
        guard !apiKey.isEmpty, !apiSecret.isEmpty else { throw LastFMError.missingCredentials }

        var all = params
        all["method"] = method
        all["api_key"] = apiKey
        all["api_sig"] = LastFMRequestSigner.signature(params: all, secret: apiSecret)
        all["format"] = "json"

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = LastFMRequestSigner.formBody(all)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let apiError = try? JSONDecoder().decode(LastFMAPIErrorResponse.self, from: data) {
            throw LastFMError.apiError(code: apiError.error, message: apiError.message)
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw LastFMError.httpError(statusCode: http.statusCode)
        }
        return data
    }

    private func call<T: Decodable>(method: String, params: [String: String] = [:], as type: T.Type) async throws -> T {
        let data = try await call(method: method, params: params)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw LastFMError.decodingError(error)
        }
    }
}
