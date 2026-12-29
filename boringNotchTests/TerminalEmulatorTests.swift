import XCTest
@testable import boringNotch

final class TerminalEmulatorTests: XCTestCase {
    private func emulator(_ columns: Int = 10, _ rows: Int = 4, _ input: String = "") -> TerminalEmulator {
        let emulator = TerminalEmulator(columns: columns, rows: rows)
        emulator.feed(input)
        return emulator
    }

    private func cell(_ emulator: TerminalEmulator, row: Int, column: Int) -> TerminalCell {
        emulator.line(at: emulator.scrollback.count + row)[column]
    }

    func testPrintsAndWrapsAtTheRightEdge() {
        let screen = emulator(5, 3, "abcdefg")
        XCTAssertEqual(screen.screenText, "abcde\nfg\n")
        XCTAssertEqual(screen.cursorRow, 1)
        XCTAssertEqual(screen.cursorColumn, 2)
    }

    func testWriteToLastColumnWaitsBeforeWrapping() {
        let screen = emulator(5, 3, "abcde")
        XCTAssertEqual(screen.cursorRow, 0)
        XCTAssertEqual(screen.cursorColumn, 4)
        screen.feed("\r\n")
        XCTAssertEqual(screen.screenText, "abcde\n\n", "CR LF after a full line must not add a blank line")
    }

    func testCarriageReturnLineFeedAndBackspace() {
        let screen = emulator(10, 3, "hello\rj\nx\u{8}y")
        XCTAssertEqual(screen.screenText, "jello\n y\n")
    }

    func testScrollingPushesLinesIntoScrollback() {
        let screen = emulator(5, 2, "1\r\n2\r\n3\r\n4")
        XCTAssertEqual(screen.screenText, "3\n4")
        XCTAssertEqual(screen.scrollback.count, 2)
        XCTAssertEqual(screen.text(ofLine: 0), "1")
        XCTAssertEqual(screen.totalLines, 4)
    }

    func testCursorPositionAndRelativeMoves() {
        let screen = emulator(10, 5, "\u{1B}[3;4HX\u{1B}[2AY\u{1B}[10CZ\u{1B}[GW")
        XCTAssertEqual(screen.screenText, "W   Y    Z\n\n   X\n\n")
    }

    func testCursorMovesClampToTheScreen() {
        let screen = emulator(10, 3, "\u{1B}[99;99H")
        XCTAssertEqual(screen.cursorRow, 2)
        XCTAssertEqual(screen.cursorColumn, 9)
        screen.feed("\u{1B}[0;0H")
        XCTAssertEqual(screen.cursorRow, 0)
        XCTAssertEqual(screen.cursorColumn, 0)
    }

    func testEraseInLineAndDisplay() {
        let screen = emulator(6, 3, "aaaaaa\r\nbbbbbb\r\ncccccc")
        screen.feed("\u{1B}[2;3H\u{1B}[K")
        XCTAssertEqual(screen.screenText, "aaaaaa\nbb\ncccccc")
        screen.feed("\u{1B}[1K")
        XCTAssertEqual(screen.screenText, "aaaaaa\n\ncccccc")
        screen.feed("\u{1B}[J")
        XCTAssertEqual(screen.screenText, "aaaaaa\n\n")
        screen.feed("\u{1B}[2J")
        XCTAssertEqual(screen.screenText, "\n\n")
    }

    func testInsertAndDeleteCharacters() {
        let screen = emulator(8, 2, "abcdef\u{1B}[1;3H\u{1B}[2@")
        XCTAssertEqual(screen.screenText, "ab  cdef\n")
        screen.feed("\u{1B}[3P")
        XCTAssertEqual(screen.screenText, "abdef\n")
        screen.feed("\u{1B}[2X")
        XCTAssertEqual(screen.screenText, "ab  f\n")
    }

    func testInsertAndDeleteLinesInsideScrollRegion() {
        let screen = emulator(4, 4, "1\r\n2\r\n3\r\n4")
        screen.feed("\u{1B}[2;3r") // region rows 2-3
        screen.feed("\u{1B}[2;1H\u{1B}[L")
        XCTAssertEqual(screen.screenText, "1\n\n2\n4")
        screen.feed("\u{1B}[M")
        XCTAssertEqual(screen.screenText, "1\n2\n\n4")
    }

    func testScrollRegionKeepsLinesOutsideItAndScrollbackClean() {
        let screen = emulator(4, 4, "top\r\n\r\n\r\nbot")
        screen.feed("\u{1B}[2;3r\u{1B}[3;1Ha\r\nb\r\nc")
        XCTAssertEqual(screen.screenText, "top\nb\nc\nbot")
        XCTAssertTrue(screen.scrollback.isEmpty, "scrolling a region below the top must not fill the scrollback")
    }

    func testReverseIndexAtTopScrollsDown() {
        let screen = emulator(4, 3, "a\r\nb\u{1B}[H\u{1B}M")
        XCTAssertEqual(screen.screenText, "\na\nb")
    }

    func testColoursAndStyles() {
        let screen = emulator(20, 2, "\u{1B}[1;31mA\u{1B}[38;5;200mB\u{1B}[38;2;1;2;3;44mC\u{1B}[0mD\u{1B}[7;92mE\u{1B}[27;39;48:2::9:8:7mF")
        XCTAssertEqual(cell(screen, row: 0, column: 0).attributes, TerminalAttributes(foreground: .indexed(1), style: .bold))
        XCTAssertEqual(cell(screen, row: 0, column: 1).attributes.foreground, .indexed(200))
        XCTAssertEqual(cell(screen, row: 0, column: 2).attributes.foreground, .rgb(1, 2, 3))
        XCTAssertEqual(cell(screen, row: 0, column: 2).attributes.background, .indexed(4))
        XCTAssertEqual(cell(screen, row: 0, column: 3).attributes, TerminalAttributes())
        XCTAssertEqual(cell(screen, row: 0, column: 4).attributes, TerminalAttributes(foreground: .indexed(10), style: .inverse))
        XCTAssertEqual(cell(screen, row: 0, column: 5).attributes, TerminalAttributes(background: .rgb(9, 8, 7)))
    }

    func testEraseUsesCurrentBackground() {
        let screen = emulator(4, 1, "\u{1B}[41m\u{1B}[2K")
        XCTAssertEqual(cell(screen, row: 0, column: 3).attributes.background, .indexed(1))
    }

    func testAlternateScreenRestoresMainScreenAndCursor() {
        let screen = emulator(10, 3, "prompt$ ")
        screen.feed("\u{1B}[?1049h")
        XCTAssertTrue(screen.isAlternateScreen)
        XCTAssertEqual(screen.screenText, "\n\n")
        screen.feed("\u{1B}[2;2Hfull screen\r\n\r\n\r\n")
        XCTAssertTrue(screen.scrollback.isEmpty, "the alternate screen has no scrollback")
        screen.feed("\u{1B}[?1049l")
        XCTAssertFalse(screen.isAlternateScreen)
        XCTAssertEqual(screen.screenText, "prompt$\n\n")
        XCTAssertEqual(screen.cursorColumn, 8)
    }

    func testUTF8SplitAcrossChunksAndWideCharacters() {
        let screen = emulator(6, 2)
        let bytes = Array("é日本".utf8)
        screen.feed(bytes[0..<1])
        screen.feed(bytes[1..<4])
        screen.feed(bytes[4...])
        XCTAssertEqual(screen.screenText, "é日本\n")
        XCTAssertEqual(screen.cursorColumn, 5)
        XCTAssertEqual(cell(screen, row: 0, column: 1).width, 2)
        XCTAssertEqual(cell(screen, row: 0, column: 2).width, 0)
    }

    func testWideCharacterAtLastColumnWraps() {
        let screen = emulator(4, 2, "abc日")
        XCTAssertEqual(screen.screenText, "abc\n日")
    }

    func testOverwritingHalfAWideCharacterClearsTheOtherHalf() {
        let screen = emulator(6, 1, "日本\u{1B}[1;2Hx")
        XCTAssertEqual(screen.screenText, " x本")
    }

    func testCombiningMarkJoinsThePreviousCharacter() {
        let screen = emulator(6, 1, "e\u{301}x")
        XCTAssertEqual(screen.screenText, "e\u{301}x")
        XCTAssertEqual(screen.cursorColumn, 2)
    }

    func testInvalidUTF8ShowsReplacementCharacter() {
        let screen = emulator(6, 1)
        screen.feed([0x61, 0xFF, 0x62, 0xE6, 0x63])
        XCTAssertEqual(screen.screenText, "a\u{FFFD}b\u{FFFD}c")
    }

    func testTitleFromOSCWithBellAndStringTerminator() {
        let screen = emulator(10, 1, "\u{1B}]0;first\u{7}x")
        XCTAssertEqual(screen.title, "first")
        screen.feed("\u{1B}]2;second\u{1B}\\y")
        XCTAssertEqual(screen.title, "second")
        XCTAssertEqual(screen.screenText, "xy")
    }

    func testDeviceStringsAreSwallowed() {
        let screen = emulator(10, 1, "a\u{1B}P1$r0m\u{1B}\\b\u{1B}_hidden\u{1B}\\c")
        XCTAssertEqual(screen.screenText, "abc")
    }

    func testUnknownSequencesAreIgnored() {
        let screen = emulator(10, 1, "a\u{1B}[>4;2mb\u{1B}[2 qc\u{1B}[?1;2$pd")
        XCTAssertEqual(screen.screenText, "abcd")
    }

    func testReportsCursorPositionAndDeviceAttributes() {
        let screen = emulator(10, 5, "\u{1B}[3;4H\u{1B}[6n\u{1B}[c")
        XCTAssertEqual(String(decoding: screen.takeResponses(), as: UTF8.self), "\u{1B}[3;4R\u{1B}[?1;2c")
        XCTAssertTrue(screen.takeResponses().isEmpty)
    }

    func testModesTrackedForInput() {
        let screen = emulator(10, 2, "\u{1B}[?1h\u{1B}[?2004h\u{1B}[?25l\u{1B}[?1000h\u{1B}[?1006h")
        XCTAssertTrue(screen.applicationCursorKeys)
        XCTAssertTrue(screen.bracketedPaste)
        XCTAssertFalse(screen.cursorVisible)
        XCTAssertEqual(screen.mouseTracking, 1000)
        XCTAssertTrue(screen.sgrMouseReports)
        screen.feed("\u{1B}c")
        XCTAssertFalse(screen.applicationCursorKeys)
        XCTAssertFalse(screen.bracketedPaste)
        XCTAssertTrue(screen.cursorVisible)
    }

    func testLineDrawingCharset() {
        let screen = emulator(10, 1, "\u{1B}(0lqk\u{1B}(Bq")
        XCTAssertEqual(screen.screenText, "┌─┐q")
    }

    func testTabStops() {
        let screen = emulator(20, 1, "a\tb\u{1B}[3g\u{1B}[1;3H\u{1B}H\r\tc")
        XCTAssertEqual(screen.screenText, "a c     b")
    }

    func testResizeKeepsCursorLineVisible() {
        let screen = emulator(10, 4, "1\r\n2\r\n3\r\n4")
        screen.resize(columns: 4, rows: 2)
        XCTAssertEqual(screen.screenText, "3\n4")
        XCTAssertEqual(screen.cursorRow, 1)
        XCTAssertEqual(screen.scrollback.map { $0.first?.character }, ["1", "2"])
        screen.resize(columns: 6, rows: 3)
        XCTAssertEqual(screen.rows, 3)
        XCTAssertEqual(screen.columns, 6)
        XCTAssertEqual(screen.screenText, "3\n4\n")
    }

    func testSelectionTextSpansLines() {
        let screen = emulator(6, 3, "hello\r\nworld")
        let text = screen.text(from: TerminalPosition(line: 1, column: 2), to: TerminalPosition(line: 0, column: 1))
        XCTAssertEqual(text, "ello\nwor")
    }

    func testScrollbackIsCapped() {
        let screen = emulator(4, 2)
        for _ in 0..<(TerminalEmulator.scrollbackLimit + 500) { screen.feed("x\r\n") }
        XCTAssertLessThanOrEqual(screen.scrollback.count, TerminalEmulator.scrollbackLimit + 200)
        XCTAssertGreaterThanOrEqual(screen.scrollback.count, TerminalEmulator.scrollbackLimit)
    }

    func testRepeatPrecedingCharacter() {
        let screen = emulator(10, 1, "-\u{1B}[4b")
        XCTAssertEqual(screen.screenText, "-----")
    }

    func testCharacterWidths() {
        XCTAssertEqual(TerminalCharacterWidth.of("a"), 1)
        XCTAssertEqual(TerminalCharacterWidth.of("日"), 2)
        XCTAssertEqual(TerminalCharacterWidth.of("한"), 2)
        XCTAssertEqual(TerminalCharacterWidth.of("😀"), 2)
        XCTAssertEqual(TerminalCharacterWidth.of("\u{301}"), 0)
        XCTAssertEqual(TerminalCharacterWidth.of("\u{200D}"), 0)
        XCTAssertEqual(TerminalCharacterWidth.of("é"), 1)
    }
}
