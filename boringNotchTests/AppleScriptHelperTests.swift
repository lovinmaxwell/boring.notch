//
//  AppleScriptHelperTests.swift
//  boringNotchTests
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import XCTest
@testable import boringNotch

/// The scripts here name no target application, so they need no Automation permission.
final class AppleScriptHelperTests: XCTestCase {
    /// Compiling on several threads at once wedges AppleScript for the whole process.
    func testManyScriptsAtOnceAllReturnTheirOwnResult() async throws {
        try await withThrowingTaskGroup(of: (Int, Int32?).self) { group in
            for index in 1...6000 {
                group.addTask {
                    let script = """
                    set a to {}
                    repeat with i from 1 to 20
                        set end of a to (i * \(index))
                    end repeat
                    return item 20 of a
                    """
                    return (index, try await AppleScriptHelper.execute(script, timeout: 60)?.int32Value)
                }
            }
            for try await (index, value) in group {
                XCTAssertEqual(value, Int32(20 * index))
            }
        }
    }

    /// A script that is waiting must not hold back the next one, or a slow application would
    /// freeze the player controls.
    func testAWaitingScriptDoesNotHoldBackTheNextOne() async throws {
        let waiting = Task { try? await AppleScriptHelper.executeVoid("delay 3", timeout: 30) }
        try await Task.sleep(for: .milliseconds(500))

        let start = ContinuousClock.now
        let value = try await AppleScriptHelper.execute("return 2", timeout: 30)?.int32Value
        XCTAssertEqual(value, 2)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(1.5))

        await waiting.value
    }

    func testAScriptThatDoesNotCompileThrows() async {
        do {
            _ = try await AppleScriptHelper.execute("this is not applescript (")
            XCTFail("expected an error")
        } catch {
            XCTAssertFalse(error is AppleScriptError)
        }
    }
}
