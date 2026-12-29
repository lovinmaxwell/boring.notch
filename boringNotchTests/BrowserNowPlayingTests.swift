// SPDX-License-Identifier: GPL-3.0-only

import XCTest

@testable import boringNotch

/// Payload shapes captured from MediaRemote Adapter v0.9.0 while Chromium played a media session.
final class BrowserNowPlayingTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func payload(_ json: String) throws -> NowPlayingPayload {
        try JSONDecoder().decode(NowPlayingPayload.self, from: Data(json.utf8))
    }

    func testBrowserCommandListHasNoRepeat() throws {
        let browser = try payload(#"{"supportedCommands":[{"id":0,"name":"Play","enabled":true},{"id":1,"name":"Pause","enabled":true},{"id":2,"name":"TogglePlayPause","enabled":true},{"id":3,"name":"Stop","enabled":true},{"id":4,"name":"NextTrack","enabled":true},{"id":5,"name":"PreviousTrack","enabled":true},{"id":24,"name":"SeekToPlaybackPosition","enabled":true}]}"#)
        XCTAssertEqual(browser.repeatCommandSupported, false)

        let music = try payload(#"{"supportedCommands":[{"id":0,"enabled":true},{"id":25,"name":"ChangeRepeatMode","enabled":true}]}"#)
        XCTAssertEqual(music.repeatCommandSupported, true)

        let disabled = try payload(#"{"supportedCommands":[{"id":25,"enabled":false}]}"#)
        XCTAssertEqual(disabled.repeatCommandSupported, false)

        XCTAssertNil(try payload(#"{"title":"No list"}"#).repeatCommandSupported)
    }

    /// Autoplay to the next video: a full payload for the new item restarts the position.
    func testAutoplayFullPayloadResetsPosition() throws {
        var previous = PlaybackState(bundleIdentifier: "com.google.Chrome")
        previous.isPlaying = true
        previous.currentTime = 170
        previous.reportedElapsedTime = 170
        previous.lastUpdated = start

        let next = try payload(#"{"title":"Next video","elapsedTime":0,"playbackRate":1,"playing":true}"#)
        var state = previous
        state.updatePosition(from: next, isDiff: false, previous: previous, receivedAt: start.addingTimeInterval(10))
        XCTAssertEqual(state.position(at: start.addingTimeInterval(12)), 2, accuracy: 0.001)

        // Same metadata (e.g. a repeated track) arrives as a diff carrying only the new elapsed time.
        let restarted = try payload(#"{"contentItemIdentifier":"B","elapsedTime":0.16,"duration":30}"#)
        var same = previous
        same.updatePosition(from: restarted, isDiff: true, previous: previous, receivedAt: start.addingTimeInterval(10))
        XCTAssertEqual(same.currentTime, 0.16, accuracy: 0.001)
        XCTAssertEqual(same.lastUpdated, start.addingTimeInterval(10))
    }
}
