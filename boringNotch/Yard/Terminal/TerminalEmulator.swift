//
//  TerminalEmulator.swift
//  Notchyard
//
//  A small xterm-compatible screen model for the Terminal workspace: it turns the shell's output
//  bytes (UTF-8 text, C0 controls and ESC/CSI/OSC sequences) into a grid of cells. It covers what
//  shells and common full-screen tools use: cursor movement, erasing, insert/delete, scroll
//  regions, 16/256/24-bit colours, the alternate screen, DEC line drawing and a few reports.
//

import Foundation

enum TerminalColor: Hashable, Sendable {
    case `default`
    /// 0-15 are the ANSI colours, 16-231 the 6×6×6 cube, 232-255 a grey ramp.
    case indexed(UInt8)
    case rgb(UInt8, UInt8, UInt8)
}

struct TerminalStyle: OptionSet, Hashable, Sendable {
    let rawValue: UInt8
    static let bold = TerminalStyle(rawValue: 1 << 0)
    static let dim = TerminalStyle(rawValue: 1 << 1)
    static let italic = TerminalStyle(rawValue: 1 << 2)
    static let underline = TerminalStyle(rawValue: 1 << 3)
    static let inverse = TerminalStyle(rawValue: 1 << 4)
    static let invisible = TerminalStyle(rawValue: 1 << 5)
    static let strikethrough = TerminalStyle(rawValue: 1 << 6)
}

struct TerminalAttributes: Hashable, Sendable {
    var foreground: TerminalColor = .default
    var background: TerminalColor = .default
    var style: TerminalStyle = []
}

struct TerminalCell: Equatable, Sendable {
    var character: Character = " "
    /// 1 for a normal cell, 2 for the first cell of a wide character, 0 for the cell it covers.
    var width: UInt8 = 1
    var attributes = TerminalAttributes()
}

/// A position in the scrollback-plus-screen text: `line` 0 is the oldest scrollback line.
struct TerminalPosition: Comparable, Hashable, Sendable {
    var line: Int
    var column: Int

    static func < (lhs: TerminalPosition, rhs: TerminalPosition) -> Bool {
        (lhs.line, lhs.column) < (rhs.line, rhs.column)
    }
}

enum TerminalCharacterWidth {
    /// Cells a scalar takes: 0 for combining marks and joiners, 2 for wide East Asian characters
    /// and emoji, 1 otherwise.
    static func of(_ scalar: Unicode.Scalar) -> Int {
        let value = scalar.value
        if value < 0x300 { return 1 }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return 0
        default: break
        }
        if (0xFE00...0xFE0F).contains(value) { return 0 }
        if scalar.properties.isEmojiPresentation { return 2 }
        switch value {
        case 0x1100...0x115F, 0x231A...0x231B, 0x2329...0x232A, 0x2E80...0x303E, 0x3041...0x33FF,
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7A3,
             0xF900...0xFAFF, 0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6,
             0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x2FFFD, 0x30000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }
}

final class TerminalEmulator {
    private(set) var columns: Int
    private(set) var rows: Int

    /// The active screen's lines (the alternate screen's while it is shown).
    private(set) var grid: [[TerminalCell]]
    /// Lines that scrolled off the top of the main screen, oldest first.
    private(set) var scrollback: [[TerminalCell]] = []
    static let scrollbackLimit = 2000

    private(set) var cursorRow = 0
    private(set) var cursorColumn = 0
    private(set) var isAlternateScreen = false
    private(set) var title = ""

    // Modes
    private(set) var cursorVisible = true
    private(set) var applicationCursorKeys = false
    private(set) var bracketedPaste = false
    /// 1000, 1002 or 1003 while a program asks for mouse reports, else 0.
    private(set) var mouseTracking = 0
    private(set) var sgrMouseReports = false
    private var autowrap = true
    private var originMode = false
    private var insertMode = false
    private var newLineMode = false

    private var attributes = TerminalAttributes()
    private var pendingWrap = false
    private var scrollTop = 0
    private var scrollBottom: Int
    private var tabStops: [Bool]
    private var g0LineDrawing = false
    private var g1LineDrawing = false
    private var shiftOut = false
    private var lastPrinted: Unicode.Scalar?
    private var savedMainGrid: [[TerminalCell]]?

    private struct SavedCursor {
        var row = 0
        var column = 0
        var attributes = TerminalAttributes()
        var originMode = false
        var g0LineDrawing = false
        var g1LineDrawing = false
        var shiftOut = false
    }
    private var savedCursor = [SavedCursor(), SavedCursor()]

    /// Replies owed to the program (cursor position and device reports), to write back to it.
    private(set) var pendingResponses: [UInt8] = []

    // Parser
    private enum State {
        case ground, escape, escapeIntermediate, csi, csiIgnore, osc, oscEscape, stringIgnore, stringIgnoreEscape
    }
    private var state = State.ground
    private var utf8Remaining = 0
    private var utf8Value: UInt32 = 0
    private var escapeIntermediate: UInt8 = 0
    private var paramGroups: [[Int]] = []
    private var currentGroup: [Int] = []
    private var currentValue = -1
    private var privateMarker: UInt8 = 0
    private var csiIntermediate: UInt8 = 0
    private var oscBuffer: [UInt8] = []
    private static let maximumParameters = 32
    private static let maximumOSCLength = 4096

    init(columns: Int = 80, rows: Int = 24) {
        self.columns = max(2, columns)
        self.rows = max(1, rows)
        scrollBottom = self.rows - 1
        grid = Array(repeating: Array(repeating: TerminalCell(), count: self.columns), count: self.rows)
        tabStops = Self.defaultTabStops(self.columns)
    }

    // MARK: - Reading

    /// Lines of text before the screen (scrollback) plus the screen itself.
    var totalLines: Int { scrollback.count + rows }

    /// The line at `index` of the scrollback-plus-screen text.
    func line(at index: Int) -> [TerminalCell] {
        if index < scrollback.count { return scrollback[max(0, index)] }
        return grid[min(rows - 1, index - scrollback.count)]
    }

    /// Text of a line without its trailing blanks.
    func text(ofLine index: Int, from start: Int = 0, to end: Int? = nil) -> String {
        let cells = line(at: index)
        let upper = min(end ?? cells.count, cells.count)
        guard start < upper else { return "" }
        var text = ""
        for cell in cells[max(0, start)..<upper] where cell.width != 0 {
            text.append(cell.character)
        }
        while text.last == " " { text.removeLast() }
        return text
    }

    /// The screen as text, one line per row, trailing blanks removed.
    var screenText: String {
        (0..<rows).map { text(ofLine: scrollback.count + $0) }.joined(separator: "\n")
    }

    /// Text between two positions, as a selection would copy it.
    func text(from start: TerminalPosition, to end: TerminalPosition) -> String {
        let (a, b) = start <= end ? (start, end) : (end, start)
        guard a.line < totalLines else { return "" }
        var lines: [String] = []
        for index in a.line...min(b.line, totalLines - 1) {
            let from = index == a.line ? a.column : 0
            let to = index == b.line ? b.column + 1 : nil
            lines.append(text(ofLine: index, from: from, to: to))
        }
        return lines.joined(separator: "\n")
    }

    func takeResponses() -> [UInt8] {
        defer { pendingResponses.removeAll(keepingCapacity: true) }
        return pendingResponses
    }

    // MARK: - Size

    func resize(columns newColumns: Int, rows newRows: Int) {
        let newColumns = max(2, newColumns)
        let newRows = max(1, newRows)
        guard newColumns != columns || newRows != rows else { return }

        func fit(_ line: [TerminalCell]) -> [TerminalCell] {
            var line = line
            if line.count > newColumns {
                line.removeLast(line.count - newColumns)
                if line.last?.width == 2 { line[newColumns - 1] = TerminalCell() }
            } else if line.count < newColumns {
                line.append(contentsOf: Array(repeating: TerminalCell(), count: newColumns - line.count))
            }
            return line
        }

        func fitRows(_ lines: [[TerminalCell]], keepingRow row: Int, pushesScrollback: Bool) -> ([[TerminalCell]], shift: Int) {
            var lines = lines.map(fit)
            var shift = 0
            if lines.count > newRows {
                // Keep the cursor's line on screen: drop lines from the top first, then the bottom.
                shift = max(0, min(row - newRows + 1, lines.count - newRows))
                if shift > 0 {
                    if pushesScrollback { appendScrollback(Array(lines[0..<shift])) }
                    lines.removeFirst(shift)
                }
                if lines.count > newRows { lines.removeLast(lines.count - newRows) }
            } else if lines.count < newRows {
                lines.append(contentsOf: Array(repeating: Array(repeating: TerminalCell(), count: newColumns), count: newRows - lines.count))
            }
            return (lines, shift)
        }

        let (newGrid, shift) = fitRows(grid, keepingRow: cursorRow, pushesScrollback: !isAlternateScreen)
        grid = newGrid
        if let saved = savedMainGrid {
            savedMainGrid = fitRows(saved, keepingRow: savedCursor[0].row, pushesScrollback: true).0
        }
        columns = newColumns
        rows = newRows
        cursorRow = min(max(0, cursorRow - shift), rows - 1)
        cursorColumn = min(cursorColumn, columns - 1)
        for index in savedCursor.indices {
            savedCursor[index].row = min(savedCursor[index].row, rows - 1)
            savedCursor[index].column = min(savedCursor[index].column, columns - 1)
        }
        pendingWrap = false
        scrollTop = 0
        scrollBottom = rows - 1
        tabStops = Self.defaultTabStops(columns)
    }

    // MARK: - Input

    func feed(_ bytes: some Sequence<UInt8>) {
        for byte in bytes { consume(byte) }
    }

    func feed(_ text: String) {
        feed(Array(text.utf8))
    }

    private func consume(_ byte: UInt8) {
        switch state {
        case .ground:
            consumeGround(byte)
        case .escape:
            consumeEscape(byte)
        case .escapeIntermediate:
            if isControl(byte) { executeControl(byte); return }
            if (0x20...0x2F).contains(byte) {
                escapeIntermediate = byte
            } else {
                dispatchEscapeIntermediate(final: byte)
                state = .ground
            }
        case .csi:
            consumeCSI(byte)
        case .csiIgnore:
            if isControl(byte) { executeControl(byte); return }
            if (0x40...0x7E).contains(byte) { state = .ground }
        case .osc:
            switch byte {
            case 0x07: finishOSC(); state = .ground
            case 0x1B: state = .oscEscape
            case 0x18, 0x1A: state = .ground
            default:
                if oscBuffer.count < Self.maximumOSCLength { oscBuffer.append(byte) }
            }
        case .oscEscape:
            finishOSC()
            state = .ground
            if byte != 0x5C { state = .escape; consumeEscape(byte) }
        case .stringIgnore:
            switch byte {
            case 0x1B: state = .stringIgnoreEscape
            case 0x07, 0x18, 0x1A: state = .ground
            default: break
            }
        case .stringIgnoreEscape:
            state = .ground
            if byte != 0x5C { state = .escape; consumeEscape(byte) }
        }
    }

    private func isControl(_ byte: UInt8) -> Bool { byte < 0x20 || byte == 0x7F }

    private func consumeGround(_ byte: UInt8) {
        if utf8Remaining > 0 {
            if byte & 0xC0 == 0x80 {
                utf8Value = (utf8Value << 6) | UInt32(byte & 0x3F)
                utf8Remaining -= 1
                if utf8Remaining == 0 {
                    print(Unicode.Scalar(utf8Value) ?? "\u{FFFD}")
                }
                return
            }
            // A sequence cut short: show a replacement character, then handle this byte afresh.
            utf8Remaining = 0
            print("\u{FFFD}")
        }
        switch byte {
        case 0x00..<0x20, 0x7F:
            executeControl(byte)
        case 0x20..<0x80:
            print(Unicode.Scalar(byte))
        case 0xC2...0xDF:
            utf8Remaining = 1; utf8Value = UInt32(byte & 0x1F)
        case 0xE0...0xEF:
            utf8Remaining = 2; utf8Value = UInt32(byte & 0x0F)
        case 0xF0...0xF4:
            utf8Remaining = 3; utf8Value = UInt32(byte & 0x07)
        default:
            print("\u{FFFD}")
        }
    }

    private func executeControl(_ byte: UInt8) {
        switch byte {
        case 0x1B:
            utf8Remaining = 0
            escapeIntermediate = 0
            state = .escape
        case 0x18, 0x1A:
            state = .ground
        case 0x08:
            pendingWrap = false
            if cursorColumn > 0 { cursorColumn -= 1 }
        case 0x09:
            pendingWrap = false
            cursorColumn = nextTabStop(after: cursorColumn)
        case 0x0A, 0x0B, 0x0C:
            lineFeed()
            if newLineMode { cursorColumn = 0 }
        case 0x0D:
            pendingWrap = false
            cursorColumn = 0
        case 0x0E:
            shiftOut = true
        case 0x0F:
            shiftOut = false
        default:
            break // BEL, NUL, DEL and the rest are ignored.
        }
    }

    private func consumeEscape(_ byte: UInt8) {
        if isControl(byte) { executeControl(byte); return }
        state = .ground
        switch byte {
        case 0x20...0x2F:
            escapeIntermediate = byte
            state = .escapeIntermediate
        case UInt8(ascii: "["):
            paramGroups.removeAll(keepingCapacity: true)
            currentGroup.removeAll(keepingCapacity: true)
            currentValue = -1
            privateMarker = 0
            csiIntermediate = 0
            state = .csi
        case UInt8(ascii: "]"):
            oscBuffer.removeAll(keepingCapacity: true)
            state = .osc
        case UInt8(ascii: "P"), UInt8(ascii: "X"), UInt8(ascii: "^"), UInt8(ascii: "_"):
            state = .stringIgnore
        case UInt8(ascii: "7"): saveCursor()
        case UInt8(ascii: "8"): restoreCursor()
        case UInt8(ascii: "D"): lineFeed()
        case UInt8(ascii: "E"): lineFeed(); cursorColumn = 0
        case UInt8(ascii: "M"): reverseIndex()
        case UInt8(ascii: "H"): tabStops[cursorColumn] = true
        case UInt8(ascii: "c"): reset()
        default: break // ESC = / ESC > (keypad modes) and unknown finals are ignored.
        }
    }

    private func dispatchEscapeIntermediate(final byte: UInt8) {
        switch escapeIntermediate {
        case UInt8(ascii: "("): g0LineDrawing = byte == UInt8(ascii: "0")
        case UInt8(ascii: ")"): g1LineDrawing = byte == UInt8(ascii: "0")
        case UInt8(ascii: "#") where byte == UInt8(ascii: "8"):
            // Screen alignment test: fill with E.
            grid = Array(repeating: Array(repeating: TerminalCell(character: "E"), count: columns), count: rows)
            cursorRow = 0; cursorColumn = 0
        default: break
        }
    }

    private func consumeCSI(_ byte: UInt8) {
        switch byte {
        case 0x30...0x39:
            let digit = Int(byte - 0x30)
            currentValue = min(max(currentValue, 0) * 10 + digit, 99_999)
        case UInt8(ascii: ";"):
            closeParameter()
        case UInt8(ascii: ":"):
            currentGroup.append(currentValue)
            currentValue = -1
        case 0x3C...0x3F:
            if privateMarker == 0 && paramGroups.isEmpty && currentGroup.isEmpty && currentValue < 0 {
                privateMarker = byte
            } else {
                state = .csiIgnore
            }
        case 0x20...0x2F:
            csiIntermediate = byte
        case 0x40...0x7E:
            closeParameter()
            state = .ground
            dispatchCSI(final: byte)
        case 0x00..<0x20, 0x7F:
            executeControl(byte)
        default:
            state = .csiIgnore
        }
    }

    private func closeParameter() {
        currentGroup.append(currentValue)
        if paramGroups.count < Self.maximumParameters { paramGroups.append(currentGroup) }
        currentGroup.removeAll(keepingCapacity: true)
        currentValue = -1
    }

    /// Parameter `index`, or `fallback` when missing or empty.
    private func parameter(_ index: Int, _ fallback: Int) -> Int {
        guard index < paramGroups.count, let value = paramGroups[index].first, value >= 0 else { return fallback }
        return value
    }

    /// A count parameter: missing or 0 means 1.
    private func count(_ index: Int = 0) -> Int {
        max(1, parameter(index, 1))
    }

    private func dispatchCSI(final byte: UInt8) {
        if privateMarker == UInt8(ascii: "?") {
            switch byte {
            case UInt8(ascii: "h"): setPrivateModes(true)
            case UInt8(ascii: "l"): setPrivateModes(false)
            default: break
            }
            return
        }
        if privateMarker == UInt8(ascii: ">") {
            if byte == UInt8(ascii: "c") { respond("\u{1B}[>0;10;1c") }
            return
        }
        guard privateMarker == 0 else { return }
        if csiIntermediate == UInt8(ascii: "!") && byte == UInt8(ascii: "p") {
            softReset()
            return
        }
        guard csiIntermediate == 0 else { return } // DECSCUSR (" q") and friends are ignored.

        switch byte {
        case UInt8(ascii: "@"): insertCharacters(count())
        case UInt8(ascii: "A"): moveCursor(rowBy: -count())
        case UInt8(ascii: "B"), UInt8(ascii: "e"): moveCursor(rowBy: count())
        case UInt8(ascii: "C"), UInt8(ascii: "a"): moveCursor(columnBy: count())
        case UInt8(ascii: "D"): moveCursor(columnBy: -count())
        case UInt8(ascii: "E"): moveCursor(rowBy: count()); cursorColumn = 0
        case UInt8(ascii: "F"): moveCursor(rowBy: -count()); cursorColumn = 0
        case UInt8(ascii: "G"), UInt8(ascii: "`"): setCursorColumn(count() - 1)
        case UInt8(ascii: "H"), UInt8(ascii: "f"): setCursor(row: count(0) - 1, column: count(1) - 1)
        case UInt8(ascii: "I"):
            pendingWrap = false
            for _ in 0..<count() { cursorColumn = nextTabStop(after: cursorColumn) }
        case UInt8(ascii: "J"): eraseInDisplay(parameter(0, 0))
        case UInt8(ascii: "K"): eraseInLine(parameter(0, 0))
        case UInt8(ascii: "L"): insertLines(count())
        case UInt8(ascii: "M"): deleteLines(count())
        case UInt8(ascii: "P"): deleteCharacters(count())
        case UInt8(ascii: "S"): scrollUp(count())
        case UInt8(ascii: "T"): scrollDown(count())
        case UInt8(ascii: "X"): eraseCharacters(count())
        case UInt8(ascii: "Z"):
            pendingWrap = false
            for _ in 0..<count() { cursorColumn = previousTabStop(before: cursorColumn) }
        case UInt8(ascii: "b"):
            if let lastPrinted { for _ in 0..<min(count(), columns * rows) { print(lastPrinted) } }
        case UInt8(ascii: "c"): respond("\u{1B}[?1;2c")
        case UInt8(ascii: "d"): setCursor(row: count() - 1, column: cursorColumn, keepsColumn: true)
        case UInt8(ascii: "g"):
            switch parameter(0, 0) {
            case 0: tabStops[cursorColumn] = false
            case 3: tabStops = Array(repeating: false, count: columns)
            default: break
            }
        case UInt8(ascii: "h"), UInt8(ascii: "l"):
            let on = byte == UInt8(ascii: "h")
            for index in paramGroups.indices {
                switch parameter(index, 0) {
                case 4: insertMode = on
                case 20: newLineMode = on
                default: break
                }
            }
        case UInt8(ascii: "m"): selectGraphicRendition()
        case UInt8(ascii: "n"):
            switch parameter(0, 0) {
            case 5: respond("\u{1B}[0n")
            case 6:
                let row = originMode ? cursorRow - scrollTop : cursorRow
                respond("\u{1B}[\(row + 1);\(cursorColumn + 1)R")
            default: break
            }
        case UInt8(ascii: "r"):
            let top = parameter(0, 1) - 1
            let bottom = (parameter(1, rows) == 0 ? rows : parameter(1, rows)) - 1
            if top >= 0, top < bottom, bottom < rows {
                scrollTop = top
                scrollBottom = bottom
                setCursor(row: 0, column: 0)
            }
        case UInt8(ascii: "s"): saveCursor()
        case UInt8(ascii: "u"): restoreCursor()
        default: break
        }
    }

    private func setPrivateModes(_ on: Bool) {
        for index in paramGroups.indices {
            switch parameter(index, 0) {
            case 1: applicationCursorKeys = on
            case 6:
                originMode = on
                setCursor(row: 0, column: 0)
            case 7: autowrap = on
            case 25: cursorVisible = on
            case 47, 1047: switchScreen(alternate: on, clearsAlternate: on)
            case 1048: on ? saveCursor() : restoreCursor()
            case 1049:
                if on {
                    saveCursor()
                    switchScreen(alternate: true, clearsAlternate: true)
                } else {
                    switchScreen(alternate: false, clearsAlternate: false)
                    restoreCursor()
                }
            case 1000, 1002, 1003: mouseTracking = on ? parameter(index, 0) : 0
            case 1006: sgrMouseReports = on
            case 2004: bracketedPaste = on
            default: break
            }
        }
    }

    private func finishOSC() {
        let text = String(decoding: oscBuffer, as: UTF8.self)
        guard let separator = text.firstIndex(of: ";") else { return }
        switch text[..<separator] {
        case "0", "2":
            title = String(text[text.index(after: separator)...].prefix(200))
        default:
            break
        }
    }

    private func respond(_ text: String) {
        pendingResponses.append(contentsOf: text.utf8)
    }

    // MARK: - Printing

    private static let lineDrawing: [Character] = Array("◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·")

    private func print(_ scalar: Unicode.Scalar) {
        var scalar = scalar
        let lineDrawingActive = shiftOut ? g1LineDrawing : g0LineDrawing
        if lineDrawingActive, (0x60...0x7E).contains(scalar.value) {
            let mapped = Self.lineDrawing[Int(scalar.value - 0x60)]
            scalar = mapped.unicodeScalars.first ?? scalar
        }
        let width = TerminalCharacterWidth.of(scalar)
        if width == 0 {
            combine(scalar)
            return
        }
        lastPrinted = scalar

        if pendingWrap {
            pendingWrap = false
            if autowrap {
                cursorColumn = 0
                lineFeed()
            }
        }
        if width == 2 && cursorColumn == columns - 1 {
            if autowrap {
                clearWide(at: cursorRow, cursorColumn)
                grid[cursorRow][cursorColumn] = blankCell()
                cursorColumn = 0
                lineFeed()
            } else {
                cursorColumn = columns - 2
            }
        }
        if insertMode { insertCharacters(width) }

        clearWide(at: cursorRow, cursorColumn)
        grid[cursorRow][cursorColumn] = TerminalCell(character: Character(scalar), width: UInt8(width), attributes: attributes)
        if width == 2 {
            clearWide(at: cursorRow, cursorColumn + 1)
            grid[cursorRow][cursorColumn + 1] = TerminalCell(character: " ", width: 0, attributes: attributes)
        }
        cursorColumn += width
        if cursorColumn >= columns {
            cursorColumn = columns - 1
            pendingWrap = true
        }
    }

    /// Adds a combining mark or joiner to the character before the cursor.
    private func combine(_ scalar: Unicode.Scalar) {
        var column = pendingWrap ? cursorColumn : cursorColumn - 1
        guard column >= 0 else { return }
        if grid[cursorRow][column].width == 0, column > 0 { column -= 1 }
        var combined = String(grid[cursorRow][column].character)
        combined.unicodeScalars.append(scalar)
        if combined.count == 1, let character = combined.first {
            grid[cursorRow][column].character = character
        }
    }

    /// Before a cell is overwritten: blank the other half of a wide character it belongs to.
    private func clearWide(at row: Int, _ column: Int) {
        guard column >= 0, column < columns else { return }
        let cell = grid[row][column]
        if cell.width == 0, column > 0, grid[row][column - 1].width == 2 {
            grid[row][column - 1] = blankCell()
        } else if cell.width == 2, column + 1 < columns {
            grid[row][column + 1] = blankCell()
        }
    }

    /// An erased cell keeps the current background colour.
    private func blankCell() -> TerminalCell {
        TerminalCell(character: " ", width: 1, attributes: TerminalAttributes(background: attributes.background))
    }

    private func blankLine() -> [TerminalCell] {
        Array(repeating: blankCell(), count: columns)
    }

    // MARK: - Cursor

    private func moveCursor(rowBy delta: Int) {
        pendingWrap = false
        let (top, bottom) = cursorRow >= scrollTop && cursorRow <= scrollBottom ? (scrollTop, scrollBottom) : (0, rows - 1)
        cursorRow = min(max(cursorRow + delta, top), bottom)
    }

    private func moveCursor(columnBy delta: Int) {
        pendingWrap = false
        cursorColumn = min(max(cursorColumn + delta, 0), columns - 1)
    }

    private func setCursorColumn(_ column: Int) {
        pendingWrap = false
        cursorColumn = min(max(column, 0), columns - 1)
    }

    private func setCursor(row: Int, column: Int, keepsColumn: Bool = false) {
        pendingWrap = false
        if originMode {
            cursorRow = min(max(row + scrollTop, scrollTop), scrollBottom)
        } else {
            cursorRow = min(max(row, 0), rows - 1)
        }
        if !keepsColumn { cursorColumn = min(max(column, 0), columns - 1) }
    }

    private func saveCursor() {
        savedCursor[isAlternateScreen ? 1 : 0] = SavedCursor(
            row: cursorRow, column: cursorColumn, attributes: attributes, originMode: originMode,
            g0LineDrawing: g0LineDrawing, g1LineDrawing: g1LineDrawing, shiftOut: shiftOut
        )
    }

    private func restoreCursor() {
        let saved = savedCursor[isAlternateScreen ? 1 : 0]
        cursorRow = min(saved.row, rows - 1)
        cursorColumn = min(saved.column, columns - 1)
        attributes = saved.attributes
        originMode = saved.originMode
        g0LineDrawing = saved.g0LineDrawing
        g1LineDrawing = saved.g1LineDrawing
        shiftOut = saved.shiftOut
        pendingWrap = false
    }

    private func lineFeed() {
        pendingWrap = false
        if cursorRow == scrollBottom {
            scrollUp(1)
        } else if cursorRow < rows - 1 {
            cursorRow += 1
        }
    }

    private func reverseIndex() {
        pendingWrap = false
        if cursorRow == scrollTop {
            scrollDown(1)
        } else if cursorRow > 0 {
            cursorRow -= 1
        }
    }

    private func nextTabStop(after column: Int) -> Int {
        var next = column + 1
        while next < columns - 1 && !tabStops[next] { next += 1 }
        return min(next, columns - 1)
    }

    private func previousTabStop(before column: Int) -> Int {
        var previous = column - 1
        while previous > 0 && !tabStops[previous] { previous -= 1 }
        return max(previous, 0)
    }

    private static func defaultTabStops(_ columns: Int) -> [Bool] {
        (0..<columns).map { $0 > 0 && $0 % 8 == 0 }
    }

    // MARK: - Scrolling and editing

    private func scrollUp(_ lines: Int) {
        let count = min(lines, scrollBottom - scrollTop + 1)
        for _ in 0..<count {
            let removed = grid.remove(at: scrollTop)
            if scrollTop == 0 && !isAlternateScreen { appendScrollback([removed]) }
            grid.insert(blankLine(), at: scrollBottom)
        }
    }

    private func scrollDown(_ lines: Int) {
        let count = min(lines, scrollBottom - scrollTop + 1)
        for _ in 0..<count {
            grid.remove(at: scrollBottom)
            grid.insert(blankLine(), at: scrollTop)
        }
    }

    private func appendScrollback(_ lines: [[TerminalCell]]) {
        scrollback.append(contentsOf: lines)
        // Trim in batches so a long stream of output does not shift the array on every line.
        if scrollback.count > Self.scrollbackLimit + 200 {
            scrollback.removeFirst(scrollback.count - Self.scrollbackLimit)
        }
    }

    private func insertLines(_ lines: Int) {
        guard cursorRow >= scrollTop, cursorRow <= scrollBottom else { return }
        for _ in 0..<min(lines, scrollBottom - cursorRow + 1) {
            grid.remove(at: scrollBottom)
            grid.insert(blankLine(), at: cursorRow)
        }
        cursorColumn = 0
        pendingWrap = false
    }

    private func deleteLines(_ lines: Int) {
        guard cursorRow >= scrollTop, cursorRow <= scrollBottom else { return }
        for _ in 0..<min(lines, scrollBottom - cursorRow + 1) {
            grid.remove(at: cursorRow)
            grid.insert(blankLine(), at: scrollBottom)
        }
        cursorColumn = 0
        pendingWrap = false
    }

    private func insertCharacters(_ count: Int) {
        let count = min(count, columns - cursorColumn)
        clearWide(at: cursorRow, cursorColumn)
        grid[cursorRow].removeLast(count)
        grid[cursorRow].insert(contentsOf: Array(repeating: blankCell(), count: count), at: cursorColumn)
        if grid[cursorRow][columns - 1].width == 2 { grid[cursorRow][columns - 1] = blankCell() }
        pendingWrap = false
    }

    private func deleteCharacters(_ count: Int) {
        let count = min(count, columns - cursorColumn)
        clearWide(at: cursorRow, cursorColumn)
        clearWide(at: cursorRow, cursorColumn + count - 1)
        grid[cursorRow].removeSubrange(cursorColumn..<(cursorColumn + count))
        grid[cursorRow].append(contentsOf: Array(repeating: blankCell(), count: count))
        pendingWrap = false
    }

    private func eraseCharacters(_ count: Int) {
        let end = min(cursorColumn + count, columns)
        clearWide(at: cursorRow, cursorColumn)
        clearWide(at: cursorRow, end - 1)
        for column in cursorColumn..<end { grid[cursorRow][column] = blankCell() }
        pendingWrap = false
    }

    private func eraseInLine(_ mode: Int) {
        let range: Range<Int>
        switch mode {
        case 0: range = cursorColumn..<columns
        case 1: range = 0..<(cursorColumn + 1)
        case 2: range = 0..<columns
        default: return
        }
        clearWide(at: cursorRow, range.lowerBound)
        clearWide(at: cursorRow, range.upperBound - 1)
        for column in range { grid[cursorRow][column] = blankCell() }
        pendingWrap = false
    }

    private func eraseInDisplay(_ mode: Int) {
        switch mode {
        case 0:
            eraseInLine(0)
            for row in (cursorRow + 1)..<max(rows, cursorRow + 1) { grid[row] = blankLine() }
        case 1:
            eraseInLine(1)
            for row in 0..<cursorRow { grid[row] = blankLine() }
        case 2:
            for row in 0..<rows { grid[row] = blankLine() }
        case 3:
            scrollback.removeAll()
        default:
            break
        }
        pendingWrap = false
    }

    private func switchScreen(alternate: Bool, clearsAlternate: Bool) {
        guard alternate != isAlternateScreen else {
            if alternate && clearsAlternate { grid = (0..<rows).map { _ in blankLine() } }
            return
        }
        if alternate {
            savedMainGrid = grid
            grid = (0..<rows).map { _ in blankLine() }
            isAlternateScreen = true
        } else {
            grid = savedMainGrid ?? (0..<rows).map { _ in blankLine() }
            savedMainGrid = nil
            isAlternateScreen = false
        }
        scrollTop = 0
        scrollBottom = rows - 1
        pendingWrap = false
    }

    private func softReset() {
        attributes = TerminalAttributes()
        cursorVisible = true
        applicationCursorKeys = false
        autowrap = true
        originMode = false
        insertMode = false
        scrollTop = 0
        scrollBottom = rows - 1
        g0LineDrawing = false
        g1LineDrawing = false
        shiftOut = false
        savedCursor = [SavedCursor(), SavedCursor()]
    }

    private func reset() {
        softReset()
        if isAlternateScreen { switchScreen(alternate: false, clearsAlternate: false) }
        grid = (0..<rows).map { _ in blankLine() }
        scrollback.removeAll()
        cursorRow = 0
        cursorColumn = 0
        pendingWrap = false
        newLineMode = false
        bracketedPaste = false
        mouseTracking = 0
        sgrMouseReports = false
        tabStops = Self.defaultTabStops(columns)
        title = ""
    }

    // MARK: - Graphic rendition

    private func selectGraphicRendition() {
        var index = 0
        while index < paramGroups.count {
            let group = paramGroups[index]
            let code = max(group.first ?? 0, 0)
            switch code {
            case 0: attributes = TerminalAttributes()
            case 1: attributes.style.insert(.bold)
            case 2: attributes.style.insert(.dim)
            case 3: attributes.style.insert(.italic)
            case 4:
                // 4:0 turns underline off; other styles (curly, dotted) show as a plain underline.
                if group.count > 1 && group[1] == 0 {
                    attributes.style.remove(.underline)
                } else {
                    attributes.style.insert(.underline)
                }
            case 7: attributes.style.insert(.inverse)
            case 8: attributes.style.insert(.invisible)
            case 9: attributes.style.insert(.strikethrough)
            case 21: attributes.style.insert(.underline)
            case 22: attributes.style.subtract([.bold, .dim])
            case 23: attributes.style.remove(.italic)
            case 24: attributes.style.remove(.underline)
            case 27: attributes.style.remove(.inverse)
            case 28: attributes.style.remove(.invisible)
            case 29: attributes.style.remove(.strikethrough)
            case 30...37: attributes.foreground = .indexed(UInt8(code - 30))
            case 39: attributes.foreground = .default
            case 40...47: attributes.background = .indexed(UInt8(code - 40))
            case 49: attributes.background = .default
            case 90...97: attributes.foreground = .indexed(UInt8(code - 90 + 8))
            case 100...107: attributes.background = .indexed(UInt8(code - 100 + 8))
            case 38, 48:
                let color: TerminalColor?
                if group.count > 1 {
                    // Colon form: 38:5:n or 38:2:[colourspace:]r:g:b
                    color = Self.extendedColor(Array(group.dropFirst()), allowsColorSpace: true)
                } else {
                    // Semicolon form: 38;5;n or 38;2;r;g;b
                    let rest = paramGroups[(index + 1)...].map { $0.first ?? -1 }
                    color = Self.extendedColor(Array(rest), allowsColorSpace: false)
                    let mode = rest.first ?? -1
                    index += mode == 5 ? 2 : mode == 2 ? 4 : 0
                }
                if let color {
                    if code == 38 { attributes.foreground = color } else { attributes.background = color }
                }
            default:
                break
            }
            index += 1
        }
    }

    private static func extendedColor(_ values: [Int], allowsColorSpace: Bool) -> TerminalColor? {
        guard let mode = values.first else { return nil }
        func byte(_ value: Int) -> UInt8 { UInt8(clamping: max(0, value)) }
        switch mode {
        case 5:
            guard values.count > 1, values[1] >= 0 else { return nil }
            return .indexed(byte(values[1]))
        case 2:
            var channels = Array(values.dropFirst())
            if allowsColorSpace && channels.count >= 4 { channels.removeFirst() }
            guard channels.count >= 3 else { return nil }
            return .rgb(byte(channels[0]), byte(channels[1]), byte(channels[2]))
        default:
            return nil
        }
    }
}
