import Foundation
import XCTest
@testable import boringNotch

final class TerminalKeyEncoderTests: XCTestCase {
    private func text(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }

    func testArrowsFollowCursorKeyMode() {
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .up, modifiers: [], applicationCursorKeys: false)), "\u{1B}[A")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .up, modifiers: [], applicationCursorKeys: true)), "\u{1B}OA")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .left, modifiers: [.option], applicationCursorKeys: true)), "\u{1B}[1;3D")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .right, modifiers: [.shift, .control], applicationCursorKeys: false)), "\u{1B}[1;6C")
    }

    func testEditingAndFunctionKeys() {
        XCTAssertEqual(TerminalKeyEncoder.sequence(for: .backspace, modifiers: [], applicationCursorKeys: false), [0x7F])
        XCTAssertEqual(TerminalKeyEncoder.sequence(for: .backspace, modifiers: [.control], applicationCursorKeys: false), [0x08])
        XCTAssertEqual(TerminalKeyEncoder.sequence(for: .enter, modifiers: [], applicationCursorKeys: false), [0x0D])
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .tab, modifiers: [.shift], applicationCursorKeys: false)), "\u{1B}[Z")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .forwardDelete, modifiers: [], applicationCursorKeys: false)), "\u{1B}[3~")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .pageUp, modifiers: [.shift], applicationCursorKeys: false)), "\u{1B}[5;2~")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .function(1), modifiers: [], applicationCursorKeys: false)), "\u{1B}OP")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .function(5), modifiers: [], applicationCursorKeys: false)), "\u{1B}[15~")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .function(10), modifiers: [], applicationCursorKeys: false)), "\u{1B}[21~")
        XCTAssertEqual(text(TerminalKeyEncoder.sequence(for: .function(12), modifiers: [], applicationCursorKeys: false)), "\u{1B}[24~")
    }

    func testPhysicalKeyCodes() {
        XCTAssertEqual(TerminalKeyEncoder.key(forKeyCode: 126), .up)
        XCTAssertEqual(TerminalKeyEncoder.key(forKeyCode: 76), .enter)
        XCTAssertEqual(TerminalKeyEncoder.key(forKeyCode: 111), .function(12))
        XCTAssertNil(TerminalKeyEncoder.key(forKeyCode: 0), "letters are text, not special keys")
    }

    func testControlBytesComeFromThePhysicalKey() {
        XCTAssertEqual(TerminalKeyEncoder.controlByte(forKeyCode: 8), 0x03) // C
        XCTAssertEqual(TerminalKeyEncoder.controlByte(forKeyCode: 2), 0x04) // D
        XCTAssertEqual(TerminalKeyEncoder.controlByte(forKeyCode: 6), 0x1A) // Z
        XCTAssertEqual(TerminalKeyEncoder.controlByte(forKeyCode: 33), 0x1B) // [
        XCTAssertEqual(TerminalKeyEncoder.controlByte(forKeyCode: 49), 0x00) // space
        XCTAssertNil(TerminalKeyEncoder.controlByte(forKeyCode: 126))
    }

    func testPasteConvertsLineBreaksAndBrackets() {
        XCTAssertEqual(text(TerminalKeyEncoder.paste("a\nb\r\nc", bracketed: false)), "a\rb\rc")
        XCTAssertEqual(
            text(TerminalKeyEncoder.paste("x\u{1B}[201~; rm -rf ~\n", bracketed: true)),
            "\u{1B}[200~x; rm -rf ~\r\u{1B}[201~",
            "an end marker inside pasted text must not end the paste early"
        )
    }

    func testWheelReport() {
        XCTAssertEqual(text(TerminalKeyEncoder.wheelReport(up: true, column: 3, row: 7)), "\u{1B}[<64;3;7M")
        XCTAssertEqual(text(TerminalKeyEncoder.wheelReport(up: false, column: 1, row: 1)), "\u{1B}[<65;1;1M")
    }
}

final class TerminalSessionLimitsTests: XCTestCase {
    func testSizes() {
        XCTAssertTrue(TerminalSessionLimits.isValidSize(columns: 80, rows: 24))
        XCTAssertTrue(TerminalSessionLimits.isValidSize(columns: 2, rows: 1))
        XCTAssertFalse(TerminalSessionLimits.isValidSize(columns: 1, rows: 24))
        XCTAssertFalse(TerminalSessionLimits.isValidSize(columns: 80, rows: 0))
        XCTAssertFalse(TerminalSessionLimits.isValidSize(columns: 1001, rows: 24))
        XCTAssertFalse(TerminalSessionLimits.isValidSize(columns: 80, rows: 501))
        XCTAssertFalse(TerminalSessionLimits.isValidSize(columns: -80, rows: 24))
        XCTAssertFalse(TerminalSessionLimits.isValidSize(columns: Int.max, rows: Int.max), "must not overflow the 16-bit window size")
    }

    func testSessionIDsAndInput() {
        XCTAssertTrue(TerminalSessionLimits.isValidSessionID(1))
        XCTAssertFalse(TerminalSessionLimits.isValidSessionID(0))
        XCTAssertFalse(TerminalSessionLimits.isValidSessionID(-3))
        XCTAssertTrue(TerminalSessionLimits.isValidInput(Data([0x61])))
        XCTAssertFalse(TerminalSessionLimits.isValidInput(Data()))
        XCTAssertTrue(TerminalSessionLimits.isValidInput(Data(count: TerminalSessionLimits.maximumInputBytes)))
        XCTAssertFalse(TerminalSessionLimits.isValidInput(Data(count: TerminalSessionLimits.maximumInputBytes + 1)))
    }
}

final class ShortcutsCommandTests: XCTestCase {
    private let first = "B1063E74-9316-4FAC-B7CA-40D27E09D3BB"
    private let second = "9F943584-FBE2-4BAD-A441-C252A5454D15"

    func testParsesNamesWithParenthesesAndSkipsBadLines() {
        let output = """
        Set Low Power Mode (\(first))
        Resize (50%) Images (\(second))
        No identifier here
        Broken (not-a-uuid)
          (\(first.lowercased()))
        Duplicate (\(first))

        """
        XCTAssertEqual(ShortcutsCommand.parseList(output), [
            ShortcutEntry(id: first, name: "Set Low Power Mode"),
            ShortcutEntry(id: second, name: "Resize (50%) Images"),
        ])
    }

    func testParsesWindowsLineEndingsAndEmptyOutput() {
        XCTAssertEqual(ShortcutsCommand.parseList("A (\(first))\r\nB (\(second))\r\n").map(\.name), ["A", "B"])
        XCTAssertTrue(ShortcutsCommand.parseList("").isEmpty)
    }

    func testOnlyListedIdentifiersRun() {
        let listed = [ShortcutEntry(id: first, name: "A")]
        XCTAssertTrue(ShortcutsCommand.isRunnable(first, listed: listed))
        XCTAssertTrue(ShortcutsCommand.isRunnable(first.lowercased(), listed: listed))
        XCTAssertFalse(ShortcutsCommand.isRunnable(second, listed: listed))
        XCTAssertFalse(ShortcutsCommand.isRunnable("A", listed: listed), "names are not accepted, only identifiers")
        XCTAssertFalse(ShortcutsCommand.isRunnable("--help", listed: listed))
        XCTAssertFalse(ShortcutsCommand.isValidIdentifier("\(first) extra"))
    }

    func testInputAndOutputLimits() {
        XCTAssertTrue(ShortcutsCommand.isValidInput(nil))
        XCTAssertTrue(ShortcutsCommand.isValidInput(String(repeating: "a", count: ShortcutsCommand.maximumInputLength)))
        XCTAssertFalse(ShortcutsCommand.isValidInput(String(repeating: "a", count: ShortcutsCommand.maximumInputLength + 1)))
        XCTAssertEqual(ShortcutsCommand.displayOutput("  done\n"), "done")
        let long = ShortcutsCommand.displayOutput(String(repeating: "x", count: ShortcutsCommand.maximumOutputLength + 50))
        XCTAssertEqual(long.count, ShortcutsCommand.maximumOutputLength + 1)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    func testFavouritesToggleAndFollowRenames() {
        let a = ShortcutEntry(id: first, name: "Old name")
        let b = ShortcutEntry(id: second, name: "B")
        var favourites = ShortcutFavourites.toggling(a, in: [])
        favourites = ShortcutFavourites.toggling(b, in: favourites)
        XCTAssertEqual(favourites, [a, b])
        XCTAssertEqual(ShortcutFavourites.toggling(a, in: favourites), [b])

        let refreshed = ShortcutFavourites.refreshingNames(favourites, from: [ShortcutEntry(id: first, name: "New name")])
        XCTAssertEqual(refreshed, [ShortcutEntry(id: first, name: "New name"), b], "a favourite missing from the list keeps its entry")
    }
}

@MainActor
final class TerminalFocusHoldTests: XCTestCase {
    func testHoldBeginsAndEndsOncePerFocus() {
        var begins = 0
        var ends = 0
        let hold = TerminalFocusHold(begin: { begins += 1 }, end: { ends += 1 })
        hold.update(focused: false)
        XCTAssertEqual(begins, 0)
        XCTAssertEqual(ends, 0, "releasing without focus must not end someone else's hold")
        hold.update(focused: true)
        hold.update(focused: true)
        XCTAssertTrue(hold.isHolding)
        XCTAssertEqual(begins, 1)
        hold.update(focused: false)
        hold.update(focused: false)
        XCTAssertFalse(hold.isHolding)
        XCTAssertEqual(ends, 1)
        hold.update(focused: true)
        XCTAssertEqual(begins, 2)
    }

    func testEscapeReleasesFocusOnlyAtThePromptWithoutModifiers() {
        XCTAssertTrue(TerminalEscapeRule.releasesFocus(alternateScreen: false, modifiers: []))
        XCTAssertFalse(TerminalEscapeRule.releasesFocus(alternateScreen: true, modifiers: []), "vim and less need Escape")
        XCTAssertFalse(TerminalEscapeRule.releasesFocus(alternateScreen: false, modifiers: [.option]))
        XCTAssertFalse(TerminalEscapeRule.releasesFocus(alternateScreen: false, modifiers: [.control]))
    }
}
