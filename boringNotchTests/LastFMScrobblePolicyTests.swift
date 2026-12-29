//
//  LastFMScrobblePolicyTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class LastFMScrobblePolicyTests: XCTestCase {

    func testDoesNotScrobbleTracksShorterThan30Seconds() {
        XCTAssertFalse(LastFMScrobblePolicy.shouldScrobble(duration: 29, elapsed: 29))
        XCTAssertFalse(LastFMScrobblePolicy.shouldScrobble(duration: 15, elapsed: 15))
    }

    func testScrobblesAtHalfDurationForShortTracks() {
        XCTAssertFalse(LastFMScrobblePolicy.shouldScrobble(duration: 120, elapsed: 59))
        XCTAssertTrue(LastFMScrobblePolicy.shouldScrobble(duration: 120, elapsed: 60))
    }

    func testCapsThresholdAtFourMinutes() {
        // 10-minute track → threshold is 240s, not 300s
        XCTAssertFalse(LastFMScrobblePolicy.shouldScrobble(duration: 600, elapsed: 239))
        XCTAssertTrue(LastFMScrobblePolicy.shouldScrobble(duration: 600, elapsed: 240))
    }

    func testExactlyThirtySecondsUsesHalfDuration() {
        XCTAssertFalse(LastFMScrobblePolicy.shouldScrobble(duration: 30, elapsed: 14))
        XCTAssertTrue(LastFMScrobblePolicy.shouldScrobble(duration: 30, elapsed: 15))
    }

    // MARK: - Request signing

    func testSignatureSortsParametersAndSkipsFormat() {
        let params = [
            "track[0]": "Simon & Garfunkel",
            "method": "track.scrobble",
            "sk": "SK",
            "api_key": "KEY",
            "format": "json",
        ]
        // md5("api_keyKEYmethodtrack.scrobbleskSKtrack[0]Simon & GarfunkelSECRET")
        XCTAssertEqual(
            LastFMRequestSigner.signature(params: params, secret: "SECRET"),
            "d273ddc98aefe41a49a26ab6fcea6ac7"
        )
    }

    func testFormBodyEscapesReservedCharacters() {
        let body = String(decoding: LastFMRequestSigner.formBody(["artist[0]": "Simon & Garfunkel+C=é"]), as: UTF8.self)
        XCTAssertEqual(body, "artist%5B0%5D=Simon%20%26%20Garfunkel%2BC%3D%C3%A9")
    }

    // MARK: - Tracker

    private func snapshot(_ title: String, playing: Bool = true, duration: TimeInterval = 200) -> LastFMPlaybackSnapshot {
        LastFMPlaybackSnapshot(title: title, artist: "Artist", album: "Album", duration: duration, isPlaying: playing)
    }

    private func track(_ title: String, duration: TimeInterval = 200) -> LastFMTrack {
        LastFMTrack(artist: "Artist", title: title, album: "Album", duration: duration)
    }

    func testAnnouncesNowPlayingOnceAndScrobblesAfterThreshold() {
        var tracker = LastFMScrobbleTracker()
        let start = Date(timeIntervalSince1970: 1_000)

        XCTAssertEqual(tracker.update(snapshot("A"), at: start), [.nowPlaying(track("A"))])
        XCTAssertEqual(tracker.timeUntilScrobble(at: start), 100)
        XCTAssertEqual(tracker.evaluate(at: start.addingTimeInterval(99)), [])
        XCTAssertEqual(tracker.evaluate(at: start.addingTimeInterval(100)), [.scrobble(track("A"), startedAt: start)])
        XCTAssertEqual(tracker.evaluate(at: start.addingTimeInterval(150)), [], "a track is scrobbled once")
    }

    func testPausedTimeDoesNotCount() {
        var tracker = LastFMScrobbleTracker()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = tracker.update(snapshot("A"), at: start)
        XCTAssertEqual(tracker.update(snapshot("A", playing: false), at: start.addingTimeInterval(60)), [])
        XCTAssertNil(tracker.timeUntilScrobble(at: start.addingTimeInterval(500)))
        // Changing track after a long pause: only 60s were played, so nothing is scrobbled.
        XCTAssertEqual(
            tracker.update(snapshot("B"), at: start.addingTimeInterval(500)),
            [.nowPlaying(track("B"))]
        )
    }

    func testTrackChangeScrobblesPreviousTrackPlayedLongEnough() {
        var tracker = LastFMScrobbleTracker()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = tracker.update(snapshot("A"), at: start)
        XCTAssertEqual(
            tracker.update(snapshot("B"), at: start.addingTimeInterval(120)),
            [.scrobble(track("A"), startedAt: start), .nowPlaying(track("B"))]
        )
    }

    func testShortTracksAreAnnouncedButNeverScrobbled() {
        var tracker = LastFMScrobbleTracker()
        let start = Date(timeIntervalSince1970: 1_000)

        XCTAssertEqual(tracker.update(snapshot("Jingle", duration: 20), at: start), [.nowPlaying(track("Jingle", duration: 20))])
        XCTAssertNil(tracker.timeUntilScrobble(at: start))
        XCTAssertEqual(tracker.update(snapshot("B"), at: start.addingTimeInterval(20)), [.nowPlaying(track("B"))])
    }
}
