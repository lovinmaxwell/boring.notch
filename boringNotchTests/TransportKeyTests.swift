//
//  TransportKeyTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class TransportKeyTests: XCTestCase {
    private func data1(keyCode: Int, state: Int) -> Int {
        (keyCode << 16) | (state << 8)
    }

    func testPlayNextPreviousKeyDownsAreTransportKeys() {
        for keyCode in [16, 17, 18, 19, 20] {
            XCTAssertTrue(TransportKey.isKeyDown(subtype: 8, data1: data1(keyCode: keyCode, state: 0xA)))
        }
    }

    func testKeyUpsAndOtherKeysAreIgnored() {
        // Key up of previous would refresh twice per press.
        XCTAssertFalse(TransportKey.isKeyDown(subtype: 8, data1: data1(keyCode: 18, state: 0xB)))
        // Volume and brightness keys share the event subtype.
        XCTAssertFalse(TransportKey.isKeyDown(subtype: 8, data1: data1(keyCode: 0, state: 0xA)))
        XCTAssertFalse(TransportKey.isKeyDown(subtype: 8, data1: data1(keyCode: 2, state: 0xA)))
        XCTAssertFalse(TransportKey.isKeyDown(subtype: 8, data1: data1(keyCode: 21, state: 0xA)))
        XCTAssertFalse(TransportKey.isKeyDown(subtype: 7, data1: data1(keyCode: 18, state: 0xA)))
    }
}
