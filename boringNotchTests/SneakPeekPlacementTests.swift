//
//  SneakPeekPlacementTests.swift
//  boringNotchTests
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Defaults
import XCTest
@testable import boringNotch

final class SneakPeekPlacementTests: XCTestCase {
    func testTheChosenStyleIsKeptByDefault() {
        XCTAssertFalse(Defaults.Keys.sneakPeekInMenuBarWithoutNotch.defaultValue)
        for hasNotch in [true, false] {
            XCTAssertEqual(effectiveSneakPeekStyle(.standard, hasNotch: hasNotch, keptInMenuBar: false), .standard)
            XCTAssertFalse(effectiveInlineOSD(false, hasNotch: hasNotch, keptInMenuBar: false))
        }
    }

    func testOnlyADisplayWithoutANotchIsMovedIntoTheMenuBar() {
        XCTAssertEqual(effectiveSneakPeekStyle(.standard, hasNotch: false, keptInMenuBar: true), .inline)
        XCTAssertTrue(effectiveInlineOSD(false, hasNotch: false, keptInMenuBar: true))
        XCTAssertEqual(effectiveSneakPeekStyle(.standard, hasNotch: true, keptInMenuBar: true), .standard)
        XCTAssertFalse(effectiveInlineOSD(false, hasNotch: true, keptInMenuBar: true))
    }

    func testInlineStaysInline() {
        XCTAssertEqual(effectiveSneakPeekStyle(.inline, hasNotch: true, keptInMenuBar: true), .inline)
        XCTAssertTrue(effectiveInlineOSD(true, hasNotch: true, keptInMenuBar: false))
    }
}
