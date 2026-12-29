//
//  LastFMModels.swift
//  boringNotch
//
//  Created for last.fm scrobbling support.
//

import CryptoKit
import Foundation

// MARK: - API responses

struct LastFMTokenResponse: Decodable {
    let token: String
}

struct LastFMSessionResponse: Decodable {
    let session: Session

    struct Session: Decodable {
        let key: String
        let name: String
    }
}

/// last.fm reports failures as `{"error": <code>, "message": "..."}`, with or without an HTTP error status.
struct LastFMAPIErrorResponse: Decodable {
    let error: Int
    let message: String
}

// MARK: - Errors

enum LastFMError: Error, LocalizedError {
    case missingCredentials
    case notAuthorized
    case httpError(statusCode: Int)
    case apiError(code: Int, message: String)
    case decodingError(Error)

    /// last.fm error 9: the session key was revoked or is no longer valid.
    static let invalidSessionCode = 9

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "Enter your last.fm API key and shared secret first."
        case .notAuthorized:
            return "Start the authorization first."
        case .httpError(let statusCode):
            return "last.fm returned HTTP \(statusCode)."
        case .apiError(let code, let message):
            return "last.fm error \(code): \(message)"
        case .decodingError(let error):
            return "Unexpected last.fm response: \(error.localizedDescription)"
        }
    }
}

// MARK: - Request signing

enum LastFMRequestSigner {
    /// The last.fm `api_sig`: MD5 of every parameter except `format` and `api_sig`, as
    /// `<name><value>` pairs sorted by name, followed by the shared secret.
    static func signature(params: [String: String], secret: String) -> String {
        let payload = params.keys
            .filter { $0 != "format" && $0 != "api_sig" }
            .sorted()
            .map { "\($0)\(params[$0] ?? "")" }
            .joined() + secret
        return Insecure.MD5.hash(data: Data(payload.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static let formAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// `application/x-www-form-urlencoded` body; every byte outside the unreserved set is
    /// escaped so names such as "Simon & Garfunkel" or "C++" arrive intact.
    static func formBody(_ params: [String: String]) -> Data {
        let body = params.keys.sorted().map { key in
            let name = key.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? key
            let value = params[key]?.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? ""
            return "\(name)=\(value)"
        }
        .joined(separator: "&")
        return Data(body.utf8)
    }
}

// MARK: - Scrobble policy

/// last.fm scrobbling rule: scrobble after half the track duration or 4 minutes,
/// whichever is less. Tracks shorter than 30 seconds are never scrobbled.
enum LastFMScrobblePolicy {
    static func threshold(duration: TimeInterval) -> TimeInterval? {
        guard duration >= 30 else { return nil }
        return min(duration / 2.0, 240)
    }

    static func shouldScrobble(duration: TimeInterval, elapsed: TimeInterval) -> Bool {
        guard let threshold = threshold(duration: duration) else { return false }
        return elapsed >= threshold
    }
}

// MARK: - Playback tracking

/// The parts of `PlaybackState` that scrobbling depends on.
struct LastFMPlaybackSnapshot: Equatable, Sendable {
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var isPlaying: Bool
}

struct LastFMTrack: Equatable, Sendable {
    var artist: String
    var title: String
    var album: String
    var duration: TimeInterval
}

/// Follows one track at a time and decides when to announce it as now playing and when it
/// has been listened to long enough to scrobble. Only time spent playing counts, so a
/// track left paused is not scrobbled because the wall clock moved on.
struct LastFMScrobbleTracker {
    enum Action: Equatable {
        case nowPlaying(LastFMTrack)
        case scrobble(LastFMTrack, startedAt: Date)
    }

    private(set) var track: LastFMTrack?
    /// When the track first started playing; last.fm's scrobble timestamp.
    private var startedAt: Date?
    private var playedTime: TimeInterval = 0
    private var resumedAt: Date?
    private var hasAnnounced = false
    private var hasScrobbled = false

    mutating func update(_ snapshot: LastFMPlaybackSnapshot, at now: Date) -> [Action] {
        let incoming: LastFMTrack? = snapshot.title.isEmpty || snapshot.artist.isEmpty
            ? nil
            : LastFMTrack(
                artist: snapshot.artist,
                title: snapshot.title,
                album: snapshot.album,
                duration: snapshot.duration
            )

        var actions: [Action] = []
        if incoming?.artist != track?.artist || incoming?.title != track?.title {
            actions += finish(at: now)
            track = incoming
            startedAt = nil
            playedTime = 0
            resumedAt = nil
            hasAnnounced = false
            hasScrobbled = false
        } else if let incoming {
            // Same song; players often fill in the duration or album after the title.
            track = incoming
        }

        guard let track else { return actions }

        if snapshot.isPlaying {
            if resumedAt == nil { resumedAt = now }
            if startedAt == nil { startedAt = now }
            if !hasAnnounced {
                hasAnnounced = true
                actions.append(.nowPlaying(track))
            }
        } else {
            pause(at: now)
        }
        return actions + evaluate(at: now)
    }

    /// Scrobbles the current track if it has now been played long enough.
    mutating func evaluate(at now: Date) -> [Action] {
        guard let track, let startedAt, !hasScrobbled,
              LastFMScrobblePolicy.shouldScrobble(duration: track.duration, elapsed: played(at: now))
        else { return [] }
        hasScrobbled = true
        return [.scrobble(track, startedAt: startedAt)]
    }

    /// How much more playing time the current track needs before it can be scrobbled, or
    /// nil when it is paused, already scrobbled or never eligible.
    func timeUntilScrobble(at now: Date) -> TimeInterval? {
        guard let track, resumedAt != nil, !hasScrobbled,
              let threshold = LastFMScrobblePolicy.threshold(duration: track.duration)
        else { return nil }
        return max(0, threshold - played(at: now))
    }

    private mutating func finish(at now: Date) -> [Action] {
        pause(at: now)
        return evaluate(at: now)
    }

    private mutating func pause(at now: Date) {
        if let resumedAt {
            playedTime += now.timeIntervalSince(resumedAt)
            self.resumedAt = nil
        }
    }

    private func played(at now: Date) -> TimeInterval {
        playedTime + (resumedAt.map { now.timeIntervalSince($0) } ?? 0)
    }
}
