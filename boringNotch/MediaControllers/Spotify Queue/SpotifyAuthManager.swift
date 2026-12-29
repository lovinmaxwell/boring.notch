//
//  SpotifyAuthManager.swift
//  boringNotch
//
//  Spotify Web API sign-in with Authorization Code + PKCE. There is no built-in
//  Spotify app and no client secret: the user registers their own app and enters
//  its client ID in Settings. The refresh token is kept in the Keychain; the
//  short-lived access token only in memory.
//

import AppKit
import CryptoKit
import Foundation
import Network
import Security

actor SpotifyAuthManager {
    static let shared = SpotifyAuthManager()

    private static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!
    private static let randomCharacters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    /// How long the loopback callback listener waits for the browser before giving up.
    private static let authorizationTimeout: TimeInterval = 300
    private static let refreshTokenAccount = "refreshToken"

    private let session: URLSession
    private let keychain = KeychainStore(feature: "spotify")
    private var accessToken: String?
    private var refreshToken: String?
    private var tokenExpiry: Date?

    init(session: URLSession = .shared) {
        self.session = session
        refreshToken = keychain.string(for: Self.refreshTokenAccount)
    }

    var isAuthenticated: Bool {
        if let refreshToken, !refreshToken.isEmpty { return true }
        if let accessToken, let expiry = tokenExpiry, !accessToken.isEmpty, expiry > Date() {
            return true
        }
        return false
    }

    func currentAccessToken() async throws -> String {
        if let token = accessToken, let expiry = tokenExpiry, expiry > Date().addingTimeInterval(60) {
            return token
        }
        if let refreshToken {
            try await refreshAccessToken(refreshToken: refreshToken)
            if let token = accessToken {
                return token
            }
        }
        throw SpotifyAPIError.notAuthenticated
    }

    /// Opens Spotify's consent page in the browser and waits for its redirect on the
    /// loopback listener, which runs only for the duration of this call.
    func beginAuthorization() async throws {
        let clientID = SpotifyConfig.clientID
        guard !clientID.isEmpty else {
            throw SpotifyAPIError.notConfigured
        }

        let verifier = Self.generateRandomString(length: 64)
        let state = Self.generateRandomString(length: 16)
        let redirectURI = SpotifyConfig.loopbackRedirectURI
        let authURL = try Self.makeAuthorizationURL(
            clientID: clientID,
            redirectURI: redirectURI,
            codeChallenge: Self.codeChallenge(for: verifier),
            state: state
        )

        let server = SpotifyLoopbackCallbackServer(
            port: SpotifyConfig.loopbackRedirectPort,
            path: SpotifyConfig.loopbackRedirectPath,
            expectedState: state
        )
        let callbackURL = try await withTaskCancellationHandler {
            try await server.start()
            await MainActor.run {
                _ = NSWorkspace.shared.open(authURL)
            }
            return try await server.waitForCallback(timeout: Self.authorizationTimeout)
        } onCancel: {
            server.stop()
        }
        server.stop()

        let code = try Self.authorizationCode(from: callbackURL)
        try await exchangeCode(code, verifier: verifier, clientID: clientID, redirectURI: redirectURI)
    }

    func disconnect() {
        invalidateSession()
    }

    private func invalidateSession() {
        accessToken = nil
        refreshToken = nil
        tokenExpiry = nil
        try? keychain.remove(Self.refreshTokenAccount)
    }

    private static func authorizationCode(from url: URL) throws -> String {
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = queryItems.first(where: { $0.name == "error" })?.value {
            throw SpotifyAPIError.httpError(400, error)
        }
        guard let code = queryItems.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw SpotifyAPIError.invalidResponse
        }
        return code
    }

    private func exchangeCode(_ code: String, verifier: String, clientID: String, redirectURI: String) async throws {
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncodedBody([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", redirectURI),
            ("client_id", clientID),
            ("code_verifier", verifier),
        ])

        let (data, response) = try await session.data(for: request)
        try validateHTTP(response: response, data: data)
        let token = try JSONDecoder().decode(SpotifyTokenResponse.self, from: data)
        try storeTokens(token)
    }

    private func refreshAccessToken(refreshToken: String) async throws {
        let clientID = SpotifyConfig.clientID
        guard !clientID.isEmpty else { throw SpotifyAPIError.notConfigured }

        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncodedBody([
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID),
        ])

        let (data, response) = try await session.data(for: request)
        do {
            try validateHTTP(response: response, data: data)
        } catch {
            if isInvalidGrant(response: response, data: data) {
                invalidateSession()
                throw SpotifyAPIError.notAuthenticated
            }
            throw error
        }
        let token = try JSONDecoder().decode(SpotifyTokenResponse.self, from: data)
        try storeTokens(token, preserveRefreshToken: true)
    }

    private func isInvalidGrant(response: URLResponse, data: Data) -> Bool {
        guard let http = response as? HTTPURLResponse, http.statusCode == 400 else { return false }
        guard let body = String(data: data, encoding: .utf8) else { return false }
        return body.contains("invalid_grant")
    }

    /// Spotify rotates refresh tokens; the newest one replaces the Keychain item.
    private func storeTokens(_ token: SpotifyTokenResponse, preserveRefreshToken: Bool = false) throws {
        accessToken = token.accessToken
        tokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn))
        if let refresh = token.refreshToken {
            refreshToken = refresh
            try keychain.set(refresh, for: Self.refreshTokenAccount)
        } else if !preserveRefreshToken {
            refreshToken = nil
            try keychain.remove(Self.refreshTokenAccount)
        }
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw SpotifyAPIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8)
            throw SpotifyAPIError.httpError(http.statusCode, message)
        }
    }

    private static func makeAuthorizationURL(
        clientID: String,
        redirectURI: String,
        codeChallenge: String,
        state: String
    ) throws -> URL {
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: SpotifyConfig.authorizationScopes),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "state", value: state),
        ]
        guard let url = components.url else {
            throw SpotifyAPIError.invalidURL
        }
        return url
    }

    private static func codeChallenge(for verifier: String) -> String {
        let hash = SHA256.hash(data: Data(verifier.utf8))
        return Data(hash)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func generateRandomString(length: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in randomCharacters.randomElement(using: &generator)! })
    }

    private static func formEncodedBody(_ values: [(String, String)]) -> Data? {
        var components = URLComponents()
        components.queryItems = values.map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents leaves "+" unescaped in queries, which form decoding reads as a space.
        return components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
            .data(using: .utf8)
    }
}

/// One-shot HTTP listener for the OAuth redirect. Bound to 127.0.0.1 only, accepts local
/// connections only, and is torn down as soon as the redirect arrives, the wait times out
/// or the sign-in is cancelled. All mutable state is confined to `queue`.
private final class SpotifyLoopbackCallbackServer: @unchecked Sendable {
    private let port: UInt16
    private let path: String
    private let expectedState: String
    private let queue = DispatchQueue(label: "boringNotch.spotify-oauth-callback")
    private var listener: NWListener?
    private var startContinuation: CheckedContinuation<Void, Error>?
    private var callbackContinuation: CheckedContinuation<URL, Error>?
    private var result: Result<URL, Error>?

    init(port: UInt16, path: String, expectedState: String) {
        self.port = port
        self.path = path
        self.expectedState = expectedState
    }

    func start() async throws {
        guard let listenerPort = NWEndpoint.Port(rawValue: port) else {
            throw SpotifyAPIError.invalidURL
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: listenerPort)
        parameters.acceptLocalOnly = true
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                self.run(listener, reportingReadinessTo: continuation)
            }
        }
    }

    func waitForCallback(timeout: TimeInterval) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.awaitCallback(with: continuation, timeout: timeout)
            }
        }
    }

    func stop() {
        queue.async {
            self.finish(.failure(CancellationError()))
        }
    }

    // MARK: - Queue-confined

    private func run(_ listener: NWListener, reportingReadinessTo continuation: CheckedContinuation<Void, Error>) {
        if case .failure(let error) = result {
            continuation.resume(throwing: error)
            return
        }
        startContinuation = continuation
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            self?.handle(state: state)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection: connection)
        }
        listener.start(queue: queue)
    }

    private func awaitCallback(with continuation: CheckedContinuation<URL, Error>, timeout: TimeInterval) {
        if let result {
            continuation.resume(with: result)
            return
        }
        callbackContinuation = continuation
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(.failure(SpotifyAPIError.authorizationTimedOut))
        }
    }

    private func handle(state: NWListener.State) {
        switch state {
        case .ready:
            startContinuation?.resume()
            startContinuation = nil
        case .failed(let error):
            finish(.failure(error))
        default:
            break
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let callbackURL = data.flatMap(self.callbackURL(fromRequest:)) else {
                // Favicon or stray request: answer and keep waiting for the real redirect.
                self.respond(on: connection, status: "404 Not Found", body: "Not found")
                return
            }
            self.respond(on: connection, status: "200 OK", body: "You can close this window and return to Boring Notch.")
            self.finish(.success(callbackURL))
        }
    }

    /// The redirect URL, if the request is `GET <path>?…` carrying the state this sign-in sent.
    private func callbackURL(fromRequest data: Data) -> URL? {
        guard let request = String(data: data, encoding: .utf8),
              let requestLine = request.split(separator: "\r\n", maxSplits: 1).first
        else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET",
              let url = URL(string: "http://127.0.0.1:\(port)\(parts[1])"),
              url.path == path,
              URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "state" })?.value == expectedState
        else { return nil }
        return url
    }

    private func respond(on connection: NWConnection, status: String, body: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n<html><body><p>\(body)</p></body></html>"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func finish(_ outcome: Result<URL, Error>) {
        guard result == nil else { return }
        result = outcome
        listener?.cancel()
        listener = nil
        if let startContinuation {
            self.startContinuation = nil
            if case .failure(let error) = outcome {
                startContinuation.resume(throwing: error)
            } else {
                startContinuation.resume()
            }
        }
        if let callbackContinuation {
            self.callbackContinuation = nil
            callbackContinuation.resume(with: outcome)
        }
    }
}
