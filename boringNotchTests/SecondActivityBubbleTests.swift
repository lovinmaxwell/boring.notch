import XCTest
@testable import boringNotch

final class SecondActivityBubbleTests: XCTestCase {
    func testNoBubbleForZeroOrOneActivity() {
        XCTAssertNil(SecondActivityBubble.item(in: [], selectedIndex: 0))
        XCTAssertNil(SecondActivityBubble.item(in: [.music], selectedIndex: 0))
    }

    func testShowsTheNextActivityAndWraps() {
        let items: [LiveActivityItem] = [.music, .pomodoro, .keepAwake]
        XCTAssertEqual(SecondActivityBubble.item(in: items, selectedIndex: 0), .pomodoro)
        XCTAssertEqual(SecondActivityBubble.item(in: items, selectedIndex: 2), .music)
    }

    func testStaleSelectionIsClamped() {
        let items: [LiveActivityItem] = [.music, .pomodoro]
        XCTAssertEqual(SecondActivityBubble.item(in: items, selectedIndex: 7), .music)
        XCTAssertEqual(SecondActivityBubble.item(in: items, selectedIndex: -3), .pomodoro)
    }
}
