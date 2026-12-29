//
//  LockScreenWidgetRulesTests.swift
//  boringNotchTests
//

import AppKit
import Defaults
import XCTest
@testable import boringNotch

final class LockScreenWidgetRulesTests: XCTestCase {
    private func settings(
        showOnLockScreen: Bool = true,
        musicCard: Bool = true,
        infoRow: Bool = true,
        clock: Bool = true,
        battery: Bool = true,
        nextEvent: Bool = true,
        hidePrivateDetails: Bool = true,
        side: LockScreenWidgetSide = .left
    ) -> LockScreenWidgetSettings {
        LockScreenWidgetSettings(
            showOnLockScreen: showOnLockScreen, musicCard: musicCard, infoRow: infoRow,
            clock: clock, battery: battery, nextEvent: nextEvent,
            hidePrivateDetails: hidePrivateDetails, side: side
        )
    }

    private let usage = LockScreenInfoItem(id: "usage", symbol: "gauge", text: "42%", detail: "Agent", isPrivate: false)
    private let secret = LockScreenInfoItem(id: "secret", symbol: "lock", text: "x", detail: nil, isPrivate: true)

    // MARK: Visibility

    func testMusicCardNeedsTheToggleTheLockScreenNotchAndATrack() {
        XCTAssertTrue(LockScreenWidgetRules.showsMusicCard(settings(), hasTrack: true))
        XCTAssertFalse(LockScreenWidgetRules.showsMusicCard(settings(), hasTrack: false))
        XCTAssertFalse(LockScreenWidgetRules.showsMusicCard(settings(musicCard: false), hasTrack: true))
        XCTAssertFalse(LockScreenWidgetRules.showsMusicCard(settings(showOnLockScreen: false), hasTrack: true))
    }

    func testInfoRowNeedsTheToggleTheLockScreenNotchAndAChip() {
        let slots: [LockScreenInfoSlot] = [.clock]
        XCTAssertTrue(LockScreenWidgetRules.showsInfoRow(settings(), slots: slots))
        XCTAssertFalse(LockScreenWidgetRules.showsInfoRow(settings(), slots: []))
        XCTAssertFalse(LockScreenWidgetRules.showsInfoRow(settings(infoRow: false), slots: slots))
        XCTAssertFalse(LockScreenWidgetRules.showsInfoRow(settings(showOnLockScreen: false), slots: slots))
    }

    func testDefaultsKeepEveryWidgetOffAndPrivateDetailsHidden() {
        XCTAssertFalse(Defaults.Keys.lockScreenMusicCard.defaultValue)
        XCTAssertFalse(Defaults.Keys.lockScreenInfoRow.defaultValue)
        XCTAssertTrue(Defaults.Keys.lockScreenHidePrivateDetails.defaultValue)
        XCTAssertFalse(Defaults.Keys.unlockSoundEnabled.defaultValue)
    }

    // MARK: Chips

    func testChipsFollowTheirTogglesInOrder() {
        XCTAssertEqual(
            LockScreenWidgetRules.infoSlots(settings(), hasBattery: true, extras: [usage]),
            [.clock, .battery, .nextEvent, .extra(usage)]
        )
        XCTAssertEqual(
            LockScreenWidgetRules.infoSlots(settings(clock: false, nextEvent: false), hasBattery: true, extras: []),
            [.battery]
        )
    }

    func testBatteryChipIsDroppedOnMacsWithoutABattery() {
        XCTAssertEqual(LockScreenWidgetRules.infoSlots(settings(), hasBattery: false, extras: []), [.clock, .nextEvent])
    }

    func testPrivateExtrasAreDroppedOnlyWhilePrivateDetailsAreHidden() {
        let hidden = LockScreenWidgetRules.infoSlots(
            settings(clock: false, battery: false, nextEvent: false), hasBattery: true, extras: [secret, usage]
        )
        XCTAssertEqual(hidden, [.extra(usage)])
        let shown = LockScreenWidgetRules.infoSlots(
            settings(clock: false, battery: false, nextEvent: false, hidePrivateDetails: false),
            hasBattery: true, extras: [secret, usage]
        )
        XCTAssertEqual(shown, [.extra(secret), .extra(usage)])
    }

    func testRowIsCappedAtFourChips() {
        let extras = (0..<3).map { LockScreenInfoItem(id: "\($0)", symbol: "star", text: "\($0)", isPrivate: false) }
        let slots = LockScreenWidgetRules.infoSlots(settings(), hasBattery: true, extras: extras)
        XCTAssertEqual(slots.count, LockScreenWidgetRules.maximumInfoSlots)
        XCTAssertEqual(slots.last, .extra(extras[0]))
    }

    // MARK: Privacy

    func testMusicDetailsAreHiddenWhilePrivate() {
        let hidden = LockScreenWidgetRules.musicDisplay(title: "Song", artist: "Band", hidePrivateDetails: true)
        XCTAssertFalse(hidden.showsArtwork)
        XCTAssertNotEqual(hidden.title, "Song")
        XCTAssertEqual(hidden.artist, "")

        let shown = LockScreenWidgetRules.musicDisplay(title: "Song", artist: "Band", hidePrivateDetails: false)
        XCTAssertEqual(shown, LockScreenMusicDisplay(title: "Song", artist: "Band", showsArtwork: true))
    }

    func testEventNameIsHiddenWhilePrivateButTheTimeStays() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            LockScreenWidgetRules.eventDisplay(title: "Doctor", start: start, hidePrivateDetails: true),
            LockScreenEventDisplay(title: nil, start: start)
        )
        XCTAssertEqual(
            LockScreenWidgetRules.eventDisplay(title: "Doctor", start: start, hidePrivateDetails: false),
            LockScreenEventDisplay(title: "Doctor", start: start)
        )
    }

    // MARK: Layout

    func testColumnIsCentredVerticallyWithTheRowAboveTheCard() throws {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let frames = LockScreenWidgetLayout.frames(in: screen, side: .left, showsInfoRow: true, showsMusicCard: true)
        let row = try XCTUnwrap(frames.infoRow)
        let card = try XCTUnwrap(frames.musicCard)
        XCTAssertEqual(row.minX, LockScreenWidgetLayout.edgeInset)
        XCTAssertEqual(card.minX, LockScreenWidgetLayout.edgeInset)
        XCTAssertEqual(row.minY - card.maxY, LockScreenWidgetLayout.spacing, accuracy: 0.001)
        XCTAssertEqual((row.maxY + card.minY) / 2, screen.midY, accuracy: 0.001)
    }

    func testRightSideAndSecondaryScreenOrigin() throws {
        let screen = NSRect(x: 1512, y: -200, width: 1920, height: 1080)
        let frames = LockScreenWidgetLayout.frames(in: screen, side: .right, showsInfoRow: false, showsMusicCard: true)
        XCTAssertNil(frames.infoRow)
        let card = try XCTUnwrap(frames.musicCard)
        XCTAssertEqual(card.maxX, screen.maxX - LockScreenWidgetLayout.edgeInset)
        XCTAssertEqual(card.midY, screen.midY, accuracy: 0.001)
        XCTAssertEqual(card.size, LockScreenWidgetLayout.musicCardSize)
    }

    func testNothingShownGivesNoFrames() {
        let frames = LockScreenWidgetLayout.frames(
            in: NSRect(x: 0, y: 0, width: 800, height: 600), side: .left, showsInfoRow: false, showsMusicCard: false
        )
        XCTAssertEqual(frames, LockScreenWidgetLayout.Frames())
    }

    // MARK: Hooks

    @MainActor
    func testHookItemsReplaceByIDAndRemove() {
        let hooks = LockScreenInfoHooks.shared
        let id = "test.\(UUID().uuidString)"
        defer { hooks.remove(id: id) }
        hooks.set(LockScreenInfoItem(id: id, symbol: "a", text: "1", isPrivate: false))
        hooks.set(LockScreenInfoItem(id: id, symbol: "a", text: "2", isPrivate: false))
        XCTAssertEqual(hooks.items.filter { $0.id == id }.map(\.text), ["2"])
        hooks.remove(id: id)
        XCTAssertTrue(hooks.items.allSatisfy { $0.id != id })
    }
}

final class UnlockSoundTests: XCTestCase {
    func testCustomFileWinsOnlyWhenImported() {
        XCTAssertEqual(
            UnlockSoundSource.resolve(usesCustomFile: true, customFileName: "unlock.mp3", systemName: "Glass"),
            .custom("unlock.mp3")
        )
        XCTAssertEqual(UnlockSoundSource.resolve(usesCustomFile: true, customFileName: nil, systemName: "Glass"), .system("Glass"))
        XCTAssertEqual(UnlockSoundSource.resolve(usesCustomFile: true, customFileName: "", systemName: "Tink"), .system("Tink"))
        XCTAssertEqual(
            UnlockSoundSource.resolve(usesCustomFile: false, customFileName: "unlock.mp3", systemName: "Pop"),
            .system("Pop")
        )
    }

    func testFileCheck() {
        XCTAssertNil(UnlockSoundFileCheck.problem(fileExtension: "MP3", byteCount: 40_000, duration: 1.2))
        XCTAssertEqual(UnlockSoundFileCheck.problem(fileExtension: "txt", byteCount: 10, duration: 1), .unsupportedType)
        XCTAssertEqual(UnlockSoundFileCheck.problem(fileExtension: "wav", byteCount: 6_000_000, duration: 1), .tooLarge)
        XCTAssertEqual(UnlockSoundFileCheck.problem(fileExtension: "wav", byteCount: 100, duration: nil), .unreadable)
        XCTAssertEqual(UnlockSoundFileCheck.problem(fileExtension: "wav", byteCount: 100, duration: 0), .unreadable)
        XCTAssertEqual(UnlockSoundFileCheck.problem(fileExtension: "m4a", byteCount: 100, duration: 10.5), .tooLong)
        XCTAssertNil(UnlockSoundFileCheck.problem(fileExtension: "caf", byteCount: 100, duration: 10))
    }

    @MainActor
    func testSystemSoundListReadsAFolderAndFallsBackWhenEmpty() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unlock-sounds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(UnlockSoundPlayer.systemSoundNames(in: folder), UnlockSoundPlayer.fallbackSystemSoundNames)

        for name in ["Zed.aiff", "Alpha.aiff", "notes.txt"] {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data())
        }
        XCTAssertEqual(UnlockSoundPlayer.systemSoundNames(in: folder), ["Alpha", "Zed"])
    }
}
