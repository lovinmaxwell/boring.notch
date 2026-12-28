// SPDX-License-Identifier: GPL-3.0-only

import XCTest

@testable import boringNotch

final class PlayerModeTests: XCTestCase {
    func testRepeatCyclesThroughAllThreeModes() {
        XCTAssertEqual(RepeatMode.off.next, .all)
        XCTAssertEqual(RepeatMode.all.next, .one)
        XCTAssertEqual(RepeatMode.one.next, .off)
        XCTAssertEqual(ScriptablePlayer.appleMusic.repeatMode(after: .all), .one)
        XCTAssertEqual(ScriptablePlayer.appleMusic.repeatCommand(.one), "set song repeat to one")
    }

    func testSpotifyRepeatOnlyTogglesBecauseItsDictionaryHasAFlag() {
        XCTAssertEqual(ScriptablePlayer.spotify.repeatMode(after: .off), .all)
        XCTAssertEqual(ScriptablePlayer.spotify.repeatMode(after: .all), .off)
        XCTAssertEqual(ScriptablePlayer.spotify.repeatCommand(.all), "set repeating to true")
        XCTAssertEqual(ScriptablePlayer.spotify.repeatCommand(.off), "set repeating to false")
    }

    func testModeCommandsNameTheTargetValue() {
        XCTAssertEqual(ScriptablePlayer.appleMusic.shuffleCommand(true), "set shuffle enabled to true")
        XCTAssertEqual(ScriptablePlayer.spotify.shuffleCommand(false), "set shuffling to false")
        XCTAssertEqual(ScriptablePlayer.appleMusic.favoriteCommand(true), "set favorited of current track to true")
    }

    func testOnlyTheLastOfABurstOfCommandsReadsThePlayerBack() {
        var pending = PendingModeCommands()
        pending.begin()
        pending.begin()
        XCTAssertTrue(pending.isActive)
        XCTAssertFalse(pending.end())
        XCTAssertTrue(pending.end())
        XCTAssertFalse(pending.isActive)
    }

    /// Music's Now Playing info reports shuffle off on a new track while Music keeps shuffling.
    func testScriptablePlayerKeepsShownModesOnANewTrack() {
        var previous = PlaybackState(bundleIdentifier: MediaAppBundleID.appleMusic)
        previous.isShuffled = true
        previous.repeatMode = .one
        let modes = NowPlayingModes.resolve(
            shuffleMode: 1, repeatMode: 1, isDiff: false, bundleChanged: false, scriptable: true, previous: previous)
        XCTAssertTrue(modes.isShuffled)
        XCTAssertEqual(modes.repeatMode, .one)

        let otherPlayer = NowPlayingModes.resolve(
            shuffleMode: nil, repeatMode: nil, isDiff: false, bundleChanged: true, scriptable: true, previous: previous)
        XCTAssertFalse(otherPlayer.isShuffled)
        XCTAssertEqual(otherPlayer.repeatMode, .off)
    }

    func testOtherPlayersFollowMediaRemote() {
        var previous = PlaybackState(bundleIdentifier: "test.player")
        previous.isShuffled = true
        previous.repeatMode = .all
        let reported = NowPlayingModes.resolve(
            shuffleMode: 1, repeatMode: 2, isDiff: true, bundleChanged: false, scriptable: false, previous: previous)
        XCTAssertFalse(reported.isShuffled)
        XCTAssertEqual(reported.repeatMode, .one)

        let omitted = NowPlayingModes.resolve(
            shuffleMode: nil, repeatMode: nil, isDiff: false, bundleChanged: false, scriptable: false, previous: previous)
        XCTAssertTrue(omitted.isShuffled)
        XCTAssertEqual(omitted.repeatMode, .all)
    }

    func testUnreadableModesKeepTheirLastValue() throws {
        var state = PlaybackState(bundleIdentifier: MediaAppBundleID.appleMusic)
        state.isShuffled = true
        state.repeatMode = .all
        state.isFavorite = true

        ScriptablePlayer.appleMusic.applyModes(try run("return {false, missing value, missing value}"), to: &state)
        XCTAssertFalse(state.isFavorite)
        XCTAssertTrue(state.isShuffled)
        XCTAssertEqual(state.repeatMode, .all)

        ScriptablePlayer.appleMusic.applyModes(try run("return {missing value, false, 2}"), to: &state)
        XCTAssertFalse(state.isFavorite)
        XCTAssertFalse(state.isShuffled)
        XCTAssertEqual(state.repeatMode, .one)
    }

    func testSpotifyModesNeverTouchFavorite() throws {
        var state = PlaybackState(bundleIdentifier: MediaAppBundleID.spotify)
        state.isFavorite = true
        ScriptablePlayer.spotify.applyModes(try run("return {missing value, true, true}"), to: &state)
        XCTAssertTrue(state.isFavorite)
        XCTAssertTrue(state.isShuffled)
        XCTAssertEqual(state.repeatMode, .all)
    }

    private func run(_ source: String) throws -> NSAppleEventDescriptor {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return try XCTUnwrap(result, "\(String(describing: error))")
    }
}
