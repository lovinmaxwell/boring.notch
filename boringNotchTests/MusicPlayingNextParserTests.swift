//
//  MusicPlayingNextParserTests.swift
//  boringNotchTests
//
//  Fixtures follow the element layout of the Music app's Playing Next panel (a group
//  "headerContainer" holding the AutoPlay switch and a scroll area with a table).
//

import XCTest
@testable import boringNotch

final class MusicPlayingNextParserTests: XCTestCase {
    private func text(_ value: String) -> AXNodeSnapshot {
        AXNodeSnapshot(role: "AXStaticText", text: value)
    }

    private func songRow(_ title: String, _ artistLine: String, duration: String = "3:41") -> AXNodeSnapshot {
        AXNodeSnapshot(role: "AXRow", children: [
            AXNodeSnapshot(role: "AXCell", children: [
                AXNodeSnapshot(role: "AXImage"),
                AXNodeSnapshot(role: "AXGroup", children: [text(title), text(artistLine)]),
                text(duration)
            ])
        ])
    }

    private func headingRow(_ title: String) -> AXNodeSnapshot {
        AXNodeSnapshot(role: "AXRow", children: [AXNodeSnapshot(role: "AXCell", children: [text(title)])])
    }

    private func container(rows: [AXNodeSnapshot], identifier: String? = "headerContainer") -> AXNodeSnapshot {
        AXNodeSnapshot(role: "AXGroup", identifier: identifier, children: [
            AXNodeSnapshot(role: "AXScrollArea", identifier: "scroller", children: [
                AXNodeSnapshot(role: "AXTable", identifier: "table", children: [AXNodeSnapshot(role: "AXColumn")] + rows)
            ]),
            AXNodeSnapshot(role: "AXCheckBox", identifier: "autoplay", isOn: false),
            AXNodeSnapshot(role: "AXCheckBox", identifier: "crossfade", isOn: false)
        ])
    }

    func testReadsTitlesAndArtistsAndSkipsHeadings() {
        let reading = MusicPlayingNextParser.reading(fromQueueContainer: container(rows: [
            headingRow("Playing Next"),
            songRow("Song One", "Artist A — Album X"),
            songRow("Song Two", "Artist B"),
            headingRow("Autoplay")
        ]))
        XCTAssertEqual(reading.status, .ok)
        XCTAssertEqual(reading.items, [
            MusicPlayingNextItem(title: "Song One", artist: "Artist A"),
            MusicPlayingNextItem(title: "Song Two", artist: "Artist B")
        ])
    }

    func testEmptyQueueIsOkAndEmpty() {
        let reading = MusicPlayingNextParser.reading(fromQueueContainer: container(rows: []))
        XCTAssertEqual(reading, MusicPlayingNextReading(status: .ok, items: []))
    }

    func testMissingPanelAndMissingTable() {
        XCTAssertEqual(MusicPlayingNextParser.reading(fromQueueContainer: nil).status, .listHidden)
        let noTable = AXNodeSnapshot(role: "AXGroup", identifier: "headerContainer", children: [text("Playing Next")])
        XCTAssertEqual(MusicPlayingNextParser.reading(fromQueueContainer: noTable).status, .unreadable)
    }

    func testRecognisesThePanelByIdentifierOrAutoplaySwitch() {
        XCTAssertTrue(MusicPlayingNextParser.isQueueContainer(role: "AXGroup", identifier: "headerContainer", childSignatures: []))
        XCTAssertTrue(MusicPlayingNextParser.isQueueContainer(
            role: "AXGroup", identifier: nil,
            childSignatures: [(role: "AXScrollArea", identifier: "scroller"), (role: "AXCheckBox", identifier: "autoplay")]
        ))
        XCTAssertFalse(MusicPlayingNextParser.isQueueContainer(role: "AXGroup", identifier: "sidebarScroller", childSignatures: []))
        XCTAssertFalse(MusicPlayingNextParser.isQueueContainer(role: "AXTable", identifier: "headerContainer", childSignatures: []))
        XCTAssertFalse(MusicPlayingNextParser.shouldSearchInside(role: "AXTable"))
        XCTAssertFalse(MusicPlayingNextParser.shouldSearchInside(role: "AXOutline"))
        XCTAssertTrue(MusicPlayingNextParser.shouldSearchInside(role: "AXSplitGroup"))
    }

    func testDurationsAreNotTitles() {
        XCTAssertTrue(MusicPlayingNextParser.isDuration("3:41"))
        XCTAssertTrue(MusicPlayingNextParser.isDuration("1:02:03"))
        XCTAssertFalse(MusicPlayingNextParser.isDuration("1999"))
        XCTAssertFalse(MusicPlayingNextParser.isDuration("Song 2"))
        XCTAssertFalse(MusicPlayingNextParser.isDuration("Re:Stacks"))
        let row = AXNodeSnapshot(role: "AXRow", children: [text("1999"), text("Band"), text("2:10")])
        XCTAssertEqual(MusicPlayingNextParser.items(inQueueContainer: container(rows: [row])), [MusicPlayingNextItem(title: "1999", artist: "Band")])
    }

    func testLimitsTheNumberOfItems() {
        let rows = (0..<40).map { songRow("Song \($0)", "Artist") }
        XCTAssertEqual(MusicPlayingNextParser.items(inQueueContainer: container(rows: rows))?.count, MusicPlayingNextParser.maximumItems)
    }

    func testReadingRoundTripsThroughJSON() throws {
        let reading = MusicPlayingNextReading(status: .ok, items: [MusicPlayingNextItem(title: "A", artist: "B")])
        let decoded = try JSONDecoder().decode(MusicPlayingNextReading.self, from: JSONEncoder().encode(reading))
        XCTAssertEqual(decoded, reading)
    }

    // MARK: Filter

    func testDropsSongsUpToTheCurrentOne() {
        let items = [
            MusicPlayingNextItem(title: "Earlier", artist: "X"),
            MusicPlayingNextItem(title: "Now", artist: "Band"),
            MusicPlayingNextItem(title: "Later", artist: "Y")
        ]
        XCTAssertEqual(MusicPlayingNextFilter.upcoming(items, currentTitle: "now", currentArtist: "Band"), [items[2]])
    }

    func testKeepsTheListWhenTheCurrentSongIsNotInIt() {
        let items = [MusicPlayingNextItem(title: "Later", artist: "Y")]
        XCTAssertEqual(MusicPlayingNextFilter.upcoming(items, currentTitle: "Now", currentArtist: "Band"), items)
        XCTAssertEqual(MusicPlayingNextFilter.upcoming(items, currentTitle: "", currentArtist: ""), items)
    }

    func testSameTitleByAnotherArtistIsNotTheCurrentSong() {
        let items = [MusicPlayingNextItem(title: "Intro", artist: "Other"), MusicPlayingNextItem(title: "Next", artist: "Y")]
        XCTAssertEqual(MusicPlayingNextFilter.upcoming(items, currentTitle: "Intro", currentArtist: "Band"), items)
    }
}
