//
//  IdleNotchHeightTests.swift
//  boringNotchTests
//

import XCTest
@testable import boringNotch

final class IdleNotchHeightTests: XCTestCase {
    func testIdleStripStaysThinUnlessFullHeightIsChosen() {
        XCTAssertEqual(idleNonNotchHeight(closedHeight: 28, usesFullHeight: false), 11)
        XCTAssertEqual(idleNonNotchHeight(closedHeight: 28, usesFullHeight: true), 28)
        XCTAssertEqual(idleNonNotchHeight(closedHeight: 0, usesFullHeight: true), 0)
    }
}
