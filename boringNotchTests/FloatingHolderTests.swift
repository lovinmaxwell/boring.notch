//
//  FloatingHolderTests.swift
//  boringNotchTests
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import XCTest
@testable import boringNotch

@MainActor
final class FloatingHolderTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testEmptyHolderIsTheSquareAndFilledOneAddsTheActionRow() {
        XCTAssertEqual(FloatingHolderLayout.size(itemCount: 0), FloatingDropTargetPlacement.panelSize)
        let one = FloatingHolderLayout.size(itemCount: 1)
        XCTAssertEqual(one.width, FloatingDropTargetPlacement.panelSize.width)
        XCTAssertEqual(one.height, FloatingDropTargetPlacement.panelSize.height + FloatingHolderLayout.actionBarHeight)
        XCTAssertEqual(FloatingHolderLayout.size(itemCount: 9).width, FloatingDropTargetPlacement.previewSize(itemCount: 3).width)
    }

    func testFirstHolderSitsBesideThePointer() {
        let cursor = CGPoint(x: 720, y: 450)
        XCTAssertEqual(
            FloatingHolderLayout.frame(cursor: cursor, screenFrame: screen, avoiding: []),
            FloatingDropTargetPlacement.frame(cursor: cursor, screenFrame: screen)
        )
    }

    func testANewHolderDoesNotLandOnTopOfAnOpenOne() {
        let cursor = CGPoint(x: 720, y: 450)
        let first = FloatingHolderLayout.frame(cursor: cursor, screenFrame: screen, avoiding: [])
        let second = FloatingHolderLayout.frame(cursor: cursor, screenFrame: screen, avoiding: [first])
        XCTAssertNotEqual(first, second)
        let overlap = first.intersection(second)
        XCTAssertLessThanOrEqual(overlap.width * overlap.height, 0.5 * first.width * first.height)
        let third = FloatingHolderLayout.frame(cursor: cursor, screenFrame: screen, avoiding: [first, second])
        XCTAssertNotEqual(third, second)
        XCTAssertTrue(screen.contains(third), "holders stay on screen")
    }

    func testHolderAwayFromOthersIsNotMoved() {
        let open = CGRect(x: 0, y: 0, width: 188, height: 188)
        let cursor = CGPoint(x: 1000, y: 700)
        XCTAssertEqual(
            FloatingHolderLayout.frame(cursor: cursor, screenFrame: screen, avoiding: [open]),
            FloatingDropTargetPlacement.frame(cursor: cursor, screenFrame: screen)
        )
    }

    func testOnlyAnUntouchedHolderClosesWithItsDrag() {
        XCTAssertTrue(FloatingHolderLifecycle.closesWhenDragEnds(receivedDrop: false, itemCount: 0))
        XCTAssertFalse(FloatingHolderLifecycle.closesWhenDragEnds(receivedDrop: true, itemCount: 0), "a drop still loading keeps it")
        XCTAssertFalse(FloatingHolderLifecycle.closesWhenDragEnds(receivedDrop: true, itemCount: 2))
    }

    func testKeepMovesWhatResolvesAndLeavesTheRest() {
        let text = ShelfItem(kind: .text(string: "hello"))
        let link = ShelfItem(kind: .link(url: URL(string: "https://example.com")!))
        let missing = ShelfItem(kind: .file(bookmark: Data()))
        let split = FloatingHolderKeepPolicy.split([text, missing, link]) { item in
            if case .file = item.kind { return item.fileURL != nil }
            return true
        }
        XCTAssertEqual(split.moved.map(\.id), [text.id, link.id])
        XCTAssertEqual(split.stayed.map(\.id), [missing.id])
    }

    func testHolderIgnoresTheSameItemDroppedTwiceAndForgetsDraggedOutOnes() {
        let model = FloatingHolderModel()
        let note = ShelfItem(kind: .text(string: "note"))
        model.add([note, ShelfItem(kind: .text(string: "note"))])
        XCTAssertEqual(model.items.count, 1)
        model.removeAfterDrag(note)
        XCTAssertTrue(model.isEmpty)
    }
}

final class ShelfDragOperationPolicyTests: XCTestCase {
    func testShelfFilesLeaveAsCopiesUnlessOptionIsHeld() {
        XCTAssertEqual(ShelfDragOperationPolicy.mask(outsideApplication: true, copyOnDrag: false, optionHeld: false), .copy)
        XCTAssertEqual(ShelfDragOperationPolicy.mask(outsideApplication: true, copyOnDrag: false, optionHeld: true), .move)
    }

    func testCopyOnDragSettingAlwaysCopies() {
        XCTAssertEqual(ShelfDragOperationPolicy.mask(outsideApplication: true, copyOnDrag: true, optionHeld: true), .copy)
        XCTAssertEqual(ShelfDragOperationPolicy.mask(outsideApplication: false, copyOnDrag: true, optionHeld: false), .copy)
    }

    func testDragsInsideTheAppKeepEveryOperation() {
        XCTAssertEqual(ShelfDragOperationPolicy.mask(outsideApplication: false, copyOnDrag: false, optionHeld: true), [.copy, .move, .generic])
    }
}
