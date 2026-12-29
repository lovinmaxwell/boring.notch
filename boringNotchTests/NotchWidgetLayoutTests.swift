import KeyboardShortcuts
import XCTest
@testable import boringNotch

final class NotchWidgetLayoutTests: XCTestCase {
    func testResolveDropsUnknownAndRepeatedEntries() {
        let stored = ["clock", "fromANewerBuild", "clock", "shelf"]
        XCTAssertEqual(NotchWidgetLayout.resolve(stored), [.clock, .shelf])
    }

    func testResolveCapsAtMaximum() {
        let stored = NotchWidgetKind.allCases.map(\.rawValue) + NotchWidgetKind.allCases.map(\.rawValue)
        XCTAssertLessThanOrEqual(NotchWidgetLayout.resolve(stored).count, NotchWidgetKind.maximumCount)
    }

    func testDroppingOnAnotherWidgetTakesItsSlotInBothDirections() {
        let layout: [NotchWidgetKind] = [.clock, .shelf, .todos, .battery]
        XCTAssertEqual(NotchWidgetLayout.moving(.battery, to: .shelf, in: layout), [.clock, .battery, .shelf, .todos])
        XCTAssertEqual(NotchWidgetLayout.moving(.clock, to: .todos, in: layout), [.shelf, .todos, .clock, .battery])
        XCTAssertEqual(NotchWidgetLayout.moving(.clock, to: .clock, in: layout), layout)
        XCTAssertEqual(NotchWidgetLayout.moving(.weather, to: .clock, in: layout), layout)
    }

    func testAddingSkipsDuplicatesAndAddableExcludesPresent() {
        let layout: [NotchWidgetKind] = [.clock]
        XCTAssertEqual(NotchWidgetLayout.adding(.clock, to: layout), [.clock])
        XCTAssertEqual(NotchWidgetLayout.adding(.shelf, to: layout), [.clock, .shelf])
        XCTAssertFalse(NotchWidgetLayout.addable(to: layout).contains(.clock))
        XCTAssertEqual(NotchWidgetLayout.removing(.clock, from: layout), [])
    }

    func testEveryWorkspaceHasItsOwnShortcutName() {
        let names = Set(NotchViews.shortcutWorkspaces.map(\.openShortcutName.rawValue))
        XCTAssertEqual(names.count, NotchViews.shortcutWorkspaces.count)
        XCTAssertFalse(NotchViews.shortcutWorkspaces.contains(.dailyPlanning))
    }
}
