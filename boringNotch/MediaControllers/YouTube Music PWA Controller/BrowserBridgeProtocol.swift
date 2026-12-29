//
//  BrowserBridgeProtocol.swift
//  boringNotch
//
//  Wire format spoken between Boring Notch and the browser extension that bridges
//  the YouTube Music web player. Both ends must agree on `browserBridgeProtocolVersion`.
//

import Foundation

/// Bumped only on a breaking change to the message shapes below.
let browserBridgeProtocolVersion = 1

// MARK: - Configuration

struct BrowserBridgeConfiguration: Sendable {
    let port: UInt16
    /// Per-install shared secret the extension must present in the handshake
    /// (`ws://127.0.0.1:<port>/?token=<token>`). Kept in the Keychain by `BrowserBridgePairing`.
    let token: String
    /// A client that stops sending keepalives is treated as gone.
    let clientTimeout: TimeInterval

    static let defaultPort: UInt16 = 26539
    static let defaultClientTimeout: TimeInterval = 45
    /// Unprivileged ports only.
    static let validPorts = 1024...65535

    /// Where the extension's source lives; it is never installed by the app.
    static let extensionSourceURL = URL(string: "https://github.com/TheBoredTeam/boring.notch/tree/dev/chrome-extension")!

    /// The stored port if it is usable, otherwise the default.
    static func validPort(_ value: Int) -> UInt16 {
        validPorts.contains(value) ? UInt16(value) : defaultPort
    }
}

// MARK: - Extension -> App

enum BrowserBridgeInboundType: String, Decodable, Sendable {
    case hello
    case state
    case ping
    case bye
}

/// Playback snapshot as the extension observes it in the page.
///
/// Everything except `isPlaying` is optional: the extension omits fields the page
/// hasn't populated yet rather than inventing values, so a missing field means
/// "unchanged", not "zero".
struct BrowserBridgeTrackState: Decodable, Sendable {
    let hasTrack: Bool?
    let isPlaying: Bool
    let title: String?
    let artist: String?
    let album: String?
    let artworkUrl: String?
    /// Seconds.
    let duration: Double?
    /// Seconds.
    let position: Double?
    /// Normalised 0...1.
    let volume: Double?
    let isMuted: Bool?
    /// "off", "one" or "all".
    let repeatMode: String?
    let isFavorite: Bool?
}

struct BrowserBridgeInboundMessage: Decodable, Sendable {
    let v: Int?
    let type: BrowserBridgeInboundType
    let client: String?
    let extensionId: String?
    let extensionVersion: String?
    let source: String?
    let state: BrowserBridgeTrackState?
}

// MARK: - App -> Extension

enum BrowserBridgeCommand: String, Encodable, Sendable {
    case play
    case pause
    case toggle
    case next
    case previous
    case seek
    case setVolume
    case toggleShuffle
    case toggleRepeat
    case setFavorite
}

struct BrowserBridgeOutboundMessage: Encodable, Sendable {
    let v: Int
    let type: String
    var action: BrowserBridgeCommand?
    var value: Double?
    var reason: String?
    var app: String?

    static func welcome() -> BrowserBridgeOutboundMessage {
        BrowserBridgeOutboundMessage(
            v: browserBridgeProtocolVersion, type: "welcome", app: "BoringNotch"
        )
    }

    static func pong() -> BrowserBridgeOutboundMessage {
        BrowserBridgeOutboundMessage(v: browserBridgeProtocolVersion, type: "pong")
    }

    static func error(_ reason: String) -> BrowserBridgeOutboundMessage {
        BrowserBridgeOutboundMessage(
            v: browserBridgeProtocolVersion, type: "error", reason: reason
        )
    }

    static func command(_ action: BrowserBridgeCommand, value: Double? = nil) -> BrowserBridgeOutboundMessage {
        BrowserBridgeOutboundMessage(
            v: browserBridgeProtocolVersion, type: "command", action: action, value: value
        )
    }
}

// MARK: - Errors

enum BrowserBridgeError: Error, LocalizedError, Sendable {
    case listenerFailed(String)
    case missingToken

    var errorDescription: String? {
        switch self {
        case .listenerFailed(let detail):
            return "The browser bridge could not start: \(detail)"
        case .missingToken:
            return "The browser bridge has no pairing token."
        }
    }
}
