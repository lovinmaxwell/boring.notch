//
//  IdleNotchMenuBarTests.swift
//  boringNotchTests
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Defaults
import XCTest
@testable import boringNotch

@MainActor
final class IdleNotchMenuBarTests: XCTestCase {
    /// A 1920 point display to the right of the main one.
    private let bar = CGRect(x: 1440, y: 0, width: 1920, height: 24)
    private var span: ClosedRange<CGFloat> {
        MenuBarCollisionDetector.idleNotchSpan(midX: bar.midX, closedWidth: 185)
    }

    private func covered(_ item: CGRect) -> Bool {
        MenuBarCollisionDetector.items([item], overlap: span, in: bar)
    }

    func testTheOptionIsOffByDefault() {
        XCTAssertFalse(Defaults.Keys.shrinkIdleNotchOverMenuBar.defaultValue)
    }

    func testTheSpanIsCentredAndAsWideAsTheIdleNotchIsDrawn() {
        XCTAssertEqual((span.lowerBound + span.upperBound) / 2, bar.midX)
        XCTAssertEqual(span.upperBound - span.lowerBound, 193)
    }

    func testAnItemUnderTheNotchIsCovered() {
        XCTAssertTrue(covered(CGRect(x: bar.midX - 10, y: 0, width: 30, height: 24)))
        XCTAssertTrue(covered(CGRect(x: span.upperBound - 1, y: 0, width: 30, height: 24)))
    }

    func testItemsBesideItOrElsewhereAreNot() {
        XCTAssertFalse(covered(CGRect(x: span.upperBound, y: 0, width: 30, height: 24)))
        XCTAssertFalse(covered(CGRect(x: span.lowerBound - 30, y: 0, width: 30, height: 24)))
        // Below the menu bar, and in the same place on the main display.
        XCTAssertFalse(covered(CGRect(x: bar.midX, y: 40, width: 30, height: 24)))
        XCTAssertFalse(covered(CGRect(x: 720, y: 0, width: 30, height: 24)))
    }
}
