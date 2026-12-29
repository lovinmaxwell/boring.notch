import XCTest
@testable import boringNotch

final class MediaSourcePriorityTests: XCTestCase {
    func testPlayingSourceOutranksHigherPriorityPausedSource() {
        XCTAssertEqual(
            PriorityMediaController.selectLiveIndex(active: [true, true, true], playing: [false, true, true]),
            1)
    }

    func testFallsBackToFirstActiveSourceWhenNothingPlays() {
        XCTAssertEqual(
            PriorityMediaController.selectLiveIndex(active: [false, true, true], playing: [false, false, false]),
            1)
    }

    func testInactiveSourceIsNeverLiveEvenIfItReportsPlaying() {
        XCTAssertEqual(
            PriorityMediaController.selectLiveIndex(active: [false, true], playing: [true, false]),
            1)
        XCTAssertNil(PriorityMediaController.selectLiveIndex(active: [false, false], playing: [true, true]))
    }

    func testEnabledTypesKeepNowPlayingLastAndDropDuplicates() {
        let list = [
            MediaSourceEntry(type: .nowPlaying, isEnabled: true),
            MediaSourceEntry(type: .spotify, isEnabled: true),
            MediaSourceEntry(type: .appleMusic, isEnabled: false),
            MediaSourceEntry(type: .spotify, isEnabled: true),
        ]
        XCTAssertEqual(list.enabledTypesInPriority, [.spotify, .nowPlaying])
    }

    func testSeededListPutsPreferredSourceFirstWithNowPlayingAsCatchAll() {
        let seeded = MediaSourceEntry.seededList(preferred: .spotify)
        XCTAssertEqual(seeded.first?.type, .spotify)
        XCTAssertEqual(seeded.last?.type, .nowPlaying)
        XCTAssertEqual(Set(seeded.map(\.type)), Set(MediaControllerType.allCases))
        XCTAssertEqual(seeded.enabledTypesInPriority, [.spotify, .nowPlaying])

        XCTAssertEqual(MediaSourceEntry.seededList(preferred: .nowPlaying).enabledTypesInPriority, [.nowPlaying])
    }
}
