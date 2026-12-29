//
//  AccessibilityPermissionTests.swift
//  boringNotchTests
//

import XCTest
@testable import boringNotch

final class AccessibilityPermissionTests: XCTestCase {
    func testSettingsPaneOpensOnlyWhenThePromptCanBeMissing() {
        XCTAssertTrue(AccessibilityPermission.shouldOpenSettings(prompting: true, authorized: false, majorVersion: 27))
        XCTAssertFalse(AccessibilityPermission.shouldOpenSettings(prompting: true, authorized: true, majorVersion: 27))
        XCTAssertFalse(AccessibilityPermission.shouldOpenSettings(prompting: false, authorized: false, majorVersion: 27))
        XCTAssertFalse(AccessibilityPermission.shouldOpenSettings(prompting: true, authorized: false, majorVersion: 26))
    }
}
