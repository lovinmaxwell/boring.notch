//
//  TerminalView.swift
//  Notchyard
//
//  Draws the terminal screen and takes keyboard input. Text comes in through NSTextInputClient,
//  so every keyboard layout, dead keys and input methods (with their candidate window at the
//  cursor) work; keys that are not text are encoded from their physical key code.
//

import AppKit
import Defaults
import SwiftUI

extension Defaults.Keys {
    /// Option plus a key sends Escape and the key (for shell and editor shortcuts) instead of
    /// typing the layout's Option character.
    static let terminalOptionAsMeta = Key<Bool>("terminalOptionAsMeta", default: false)
}

enum TerminalPalette {
    static let defaultForeground = NSColor(white: 0.9, alpha: 1)

    private static let ansi: [(CGFloat, CGFloat, CGFloat)] = [
        (0.20, 0.20, 0.22), (0.93, 0.35, 0.33), (0.45, 0.80, 0.42), (0.90, 0.76, 0.32),
        (0.38, 0.56, 0.95), (0.79, 0.47, 0.89), (0.33, 0.77, 0.84), (0.80, 0.80, 0.82),
        (0.47, 0.47, 0.50), (1.00, 0.47, 0.45), (0.58, 0.90, 0.54), (1.00, 0.88, 0.45),
        (0.52, 0.68, 1.00), (0.90, 0.60, 1.00), (0.48, 0.89, 0.95), (1.00, 1.00, 1.00),
    ]

    /// The colour for an index of the 256-colour table.
    static func color(index: UInt8) -> NSColor {
        let value = Int(index)
        if value < 16 {
            let (r, g, b) = ansi[value]
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }
        if value < 232 {
            let levels: [CGFloat] = [0, 95, 135, 175, 215, 255]
            let cube = value - 16
            return NSColor(
                srgbRed: levels[cube / 36] / 255, green: levels[(cube / 6) % 6] / 255,
                blue: levels[cube % 6] / 255, alpha: 1
            )
        }
        let grey = CGFloat(8 + (value - 232) * 10) / 255
        return NSColor(srgbRed: grey, green: grey, blue: grey, alpha: 1)
    }

    static func color(_ color: TerminalColor) -> NSColor? {
        switch color {
        case .default: nil
        case .indexed(let index): self.color(index: index)
        case .rgb(let r, let g, let b):
            NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }
    }

    /// Foreground and background a cell is drawn with (nil background: none).
    static func resolve(_ attributes: TerminalAttributes) -> (foreground: NSColor, background: NSColor?) {
        var foreground = color(attributes.foreground) ?? defaultForeground
        var background = color(attributes.background)
        if attributes.style.contains(.inverse) {
            let swapped = background ?? .black
            background = foreground
            foreground = swapped
        }
        if attributes.style.contains(.dim) { foreground = foreground.withAlphaComponent(0.6) }
        return (foreground, background)
    }
}

final class TerminalNSView: NSView, @preconcurrency NSTextInputClient {
    private let controller: TerminalSessionController
    private var emulator: TerminalEmulator { controller.emulator }

    private var font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private var boldFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
    private(set) var cellSize = CGSize(width: 7, height: 14)
    private let inset: CGFloat = 4

    /// Lines scrolled back into the history (0: the live screen).
    private var scrollOffset = 0
    private var scrollRemainder: CGFloat = 0
    private var selectionAnchor: TerminalPosition?
    private var selectionEnd: TerminalPosition?
    private var markedText = ""
    /// Keeps the notch open while the terminal has keyboard focus.
    private let focusHold = TerminalFocusHold()
    private var resignKeyObserver: NSObjectProtocol?

    var onFocusChange: ((Bool) -> Void)?

    init(controller: TerminalSessionController) {
        self.controller = controller
        super.init(frame: .zero)
        applyFont(size: Defaults[.terminalFontSize])
        controller.onScreenUpdate = { [weak self] in self?.needsDisplay = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func applyFont(size: Double) {
        let size = CGFloat(min(max(size, 8), 20))
        guard font.pointSize != size else { return }
        font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        boldFont = NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        let advance = ("M" as NSString).size(withAttributes: [.font: font]).width
        cellSize = CGSize(width: ceil(advance * 100) / 100, height: ceil(font.ascender - font.descender + font.leading))
        updateGridSize()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateGridSize()
    }

    private func updateGridSize() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let columns = Int((bounds.width - inset * 2) / cellSize.width)
        let rows = Int((bounds.height - inset * 2) / cellSize.height)
        controller.resize(columns: columns, rows: rows)
        scrollOffset = min(scrollOffset, emulator.scrollback.count)
    }

    // MARK: - Focus

    private var notchWindow: BoringNotchSkyLightWindow? { window as? BoringNotchSkyLightWindow }

    func focus() {
        notchWindow?.wantsKeyForTextInput = true
        window?.makeFirstResponder(self)
    }

    /// Gives keyboard focus back (Escape at the prompt, a click outside): the notch may close again.
    func releaseFocus() {
        guard let window else { return }
        if window.firstResponder === self { window.makeFirstResponder(nil) }
        focusHold.update(focused: false)
        guard let notchWindow else { return }
        notchWindow.wantsKeyForTextInput = false
        if !notchWindow.wantsKeyForCalendar, notchWindow.keyboardInputOwner == nil, notchWindow.isKeyWindow {
            notchWindow.resignKey()
        }
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        focusHold.update(focused: true)
        onFocusChange?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        focusHold.update(focused: false)
        onFocusChange?(false)
        return true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        if newWindow == nil {
            focusHold.update(focused: false)
            notchWindow?.wantsKeyForTextInput = false
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        // A click in another app takes the key window away: that releases the terminal's focus.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.firstResponder === self else { return }
                self.releaseFocus()
            }
        }
    }

    private var isFocused: Bool { window?.firstResponder === self && window?.isKeyWindow == true }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let emulator = self.emulator
        let firstLine = emulator.scrollback.count - scrollOffset
        let selection = selectionRange
        let selectionColor = NSColor.controlAccentColor.withAlphaComponent(0.4)

        for row in 0..<emulator.rows {
            let lineIndex = firstLine + row
            let cells = emulator.line(at: lineIndex)
            let y = inset + CGFloat(row) * cellSize.height
            guard y < dirtyRect.maxY, y + cellSize.height > dirtyRect.minY else { continue }

            // Backgrounds and selection.
            for column in 0..<min(cells.count, emulator.columns) {
                let cell = cells[column]
                let rect = cellRect(column: column, y: y, width: max(1, Int(cell.width)))
                if let background = TerminalPalette.resolve(cell.attributes).background, cell.width != 0 {
                    background.setFill()
                    rect.fill()
                }
                if let selection, selection.contains(TerminalPosition(line: lineIndex, column: column)) {
                    selectionColor.setFill()
                    cellRect(column: column, y: y, width: 1).fill(using: .sourceOver)
                }
            }
            drawText(cells, y: y)
        }
        drawCursor(firstLine: firstLine)
    }

    private func cellRect(column: Int, y: CGFloat, width: Int) -> CGRect {
        CGRect(x: inset + CGFloat(column) * cellSize.width, y: y, width: cellSize.width * CGFloat(width), height: cellSize.height)
    }

    /// Draws runs of ASCII cells with the same attributes as one string; other characters one by
    /// one at their own cell, so fallback fonts cannot push the columns out of line.
    private func drawText(_ cells: [TerminalCell], y: CGFloat) {
        var runStart = 0
        var run = ""
        var runAttributes: TerminalAttributes?

        func flush() {
            if let attributes = runAttributes, !run.isEmpty, run.contains(where: { $0 != " " }) {
                draw(run, attributes: attributes, at: CGPoint(x: inset + CGFloat(runStart) * cellSize.width, y: y))
            }
            run = ""
            runAttributes = nil
        }

        for column in 0..<min(cells.count, emulator.columns) {
            let cell = cells[column]
            guard cell.width != 0 else { continue }
            if cell.character.isASCII && cell.width == 1 {
                if runAttributes != cell.attributes {
                    flush()
                    runStart = column
                    runAttributes = cell.attributes
                }
                run.append(cell.character)
            } else {
                flush()
                let x = inset + CGFloat(column) * cellSize.width
                let width = cellSize.width * CGFloat(cell.width)
                let glyphWidth = (String(cell.character) as NSString).size(withAttributes: [.font: font]).width
                draw(String(cell.character), attributes: cell.attributes, at: CGPoint(x: x + max(0, (width - glyphWidth) / 2), y: y))
            }
        }
        flush()
    }

    private func draw(_ text: String, attributes: TerminalAttributes, at point: CGPoint, foreground: NSColor? = nil) {
        guard !attributes.style.contains(.invisible) else { return }
        var stringAttributes: [NSAttributedString.Key: Any] = [
            .font: attributes.style.contains(.bold) ? boldFont : font,
            .foregroundColor: foreground ?? TerminalPalette.resolve(attributes).foreground,
        ]
        if attributes.style.contains(.italic) { stringAttributes[.obliqueness] = 0.18 }
        if attributes.style.contains(.underline) { stringAttributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if attributes.style.contains(.strikethrough) { stringAttributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        (text as NSString).draw(at: point, withAttributes: stringAttributes)
    }

    private func drawCursor(firstLine: Int) {
        let emulator = self.emulator
        let cursorLine = emulator.scrollback.count + emulator.cursorRow
        let row = cursorLine - firstLine
        guard row >= 0, row < emulator.rows else { return }
        let y = inset + CGFloat(row) * cellSize.height
        let cell = emulator.line(at: cursorLine)[min(emulator.cursorColumn, emulator.columns - 1)]

        if !markedText.isEmpty {
            // Text being composed by an input method, underlined at the cursor.
            let width = markedText.unicodeScalars.reduce(0) { $0 + TerminalCharacterWidth.of($1) }
            let rect = cellRect(column: emulator.cursorColumn, y: y, width: max(1, width))
            NSColor.black.setFill()
            rect.fill()
            var attributes = TerminalAttributes()
            attributes.style = [.underline]
            draw(markedText, attributes: attributes, at: rect.origin)
            return
        }
        guard emulator.cursorVisible, controller.state == .running else { return }
        let rect = cellRect(column: emulator.cursorColumn, y: y, width: max(1, Int(cell.width)))
        if isFocused {
            TerminalPalette.defaultForeground.withAlphaComponent(0.85).setFill()
            rect.fill()
            if cell.width != 0, cell.character != " " {
                draw(String(cell.character), attributes: cell.attributes, at: rect.origin, foreground: .black)
            }
        } else {
            TerminalPalette.defaultForeground.withAlphaComponent(0.6).setStroke()
            let outline = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            outline.lineWidth = 1
            outline.stroke()
        }
    }

    // MARK: - Selection

    private var selectionRange: ClosedRange<TerminalPosition>? {
        guard let selectionAnchor, let selectionEnd, selectionAnchor != selectionEnd else { return nil }
        return min(selectionAnchor, selectionEnd)...max(selectionAnchor, selectionEnd)
    }

    private func position(for event: NSEvent) -> TerminalPosition {
        let point = convert(event.locationInWindow, from: nil)
        let row = min(max(Int((point.y - inset) / cellSize.height), 0), emulator.rows - 1)
        let column = min(max(Int((point.x - inset) / cellSize.width), 0), emulator.columns - 1)
        return TerminalPosition(line: emulator.scrollback.count - scrollOffset + row, column: column)
    }

    override func mouseDown(with event: NSEvent) {
        focus()
        let position = position(for: event)
        selectionAnchor = position
        selectionEnd = position
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard selectionAnchor != nil else { return }
        selectionEnd = position(for: event)
        needsDisplay = true
    }

    @objc func copy(_ sender: Any?) {
        guard let range = selectionRange else { return }
        let text = emulator.text(from: range.lowerBound, to: range.upperBound)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        send(TerminalKeyEncoder.paste(text, bracketed: emulator.bracketedPaste))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "c": copy(nil); return true
        case "v": paste(nil); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    // MARK: - Scrolling

    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0 else {
            super.scrollWheel(with: event)
            return
        }
        scrollRemainder += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / cellSize.height : event.scrollingDeltaY
        let lines = Int(scrollRemainder)
        guard lines != 0 else { return }
        scrollRemainder -= CGFloat(lines)

        if emulator.isAlternateScreen {
            // Full-screen programs scroll themselves: a wheel report when they asked for the
            // mouse, otherwise arrow keys (as most terminals do).
            let up = lines > 0
            for _ in 0..<min(abs(lines), 10) {
                if emulator.mouseTracking != 0 && emulator.sgrMouseReports {
                    let point = position(for: event)
                    let row = point.line - emulator.scrollback.count + 1
                    send(TerminalKeyEncoder.wheelReport(up: up, column: point.column + 1, row: row))
                } else {
                    send(TerminalKeyEncoder.sequence(
                        for: up ? .up : .down, modifiers: [], applicationCursorKeys: emulator.applicationCursorKeys))
                }
            }
            return
        }
        scrollOffset = min(max(scrollOffset + lines, 0), emulator.scrollback.count)
        needsDisplay = true
    }

    // MARK: - Keyboard

    private func send(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        if scrollOffset != 0 || selectionAnchor != nil {
            scrollOffset = 0
            selectionAnchor = nil
            selectionEnd = nil
            needsDisplay = true
        }
        controller.send(bytes)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        var modifiers: TerminalKeyModifiers = []
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }

        if TerminalKeyEncoder.key(forKeyCode: event.keyCode) == .escape, !hasMarkedText(),
           TerminalEscapeRule.releasesFocus(
               alternateScreen: controller.state == .running && emulator.isAlternateScreen, modifiers: modifiers) {
            releaseFocus()
            return
        }
        switch controller.state {
        case .exited, .failed:
            if TerminalKeyEncoder.key(forKeyCode: event.keyCode) == .enter { controller.restart() }
            return
        case .idle, .starting:
            return
        case .running:
            break
        }
        // An input method that is composing gets every key (arrows pick candidates, Return commits).
        if hasMarkedText() {
            inputContext?.handleEvent(event)
            return
        }
        if let key = TerminalKeyEncoder.key(forKeyCode: event.keyCode) {
            send(TerminalKeyEncoder.sequence(for: key, modifiers: modifiers, applicationCursorKeys: emulator.applicationCursorKeys))
            return
        }
        if flags.contains(.control) {
            if let byte = TerminalKeyEncoder.controlByte(forKeyCode: event.keyCode) {
                send(flags.contains(.option) ? [0x1B, byte] : [byte])
                return
            }
            if let characters = event.characters, let scalar = characters.unicodeScalars.first, scalar.value < 0x20 {
                send([UInt8(scalar.value)])
                return
            }
        }
        if flags.contains(.option), Defaults[.terminalOptionAsMeta],
           let characters = event.charactersIgnoringModifiers, !characters.isEmpty {
            send([0x1B] + Array(characters.utf8))
            return
        }
        inputContext?.handleEvent(event)
    }

    // MARK: - NSTextInputClient

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        markedText = ""
        needsDisplay = true
        guard controller.state == .running, !text.isEmpty else { return }
        send(Array(text.replacingOccurrences(of: "\n", with: "\r").utf8))
    }

    override func doCommand(by selector: Selector) {
        // Keys are encoded in keyDown; anything an input method hands back as a command is
        // mapped to the nearest terminal key.
        let key: TerminalKey? = switch selector {
        case #selector(insertNewline(_:)): .enter
        case #selector(insertTab(_:)): .tab
        case #selector(deleteBackward(_:)): .backspace
        case #selector(cancelOperation(_:)): .escape
        case #selector(moveUp(_:)): .up
        case #selector(moveDown(_:)): .down
        case #selector(moveLeft(_:)): .left
        case #selector(moveRight(_:)): .right
        default: nil
        }
        guard let key else { return }
        send(TerminalKeyEncoder.sequence(for: key, modifiers: [], applicationCursorKeys: emulator.applicationCursorKeys))
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        needsDisplay = true
    }

    func unmarkText() {
        markedText = ""
        needsDisplay = true
    }

    func selectedRange() -> NSRange {
        NSRange(location: NSNotFound, length: 0)
    }

    func markedRange() -> NSRange {
        markedText.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: (markedText as NSString).length)
    }

    func hasMarkedText() -> Bool { !markedText.isEmpty }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    /// Where the input method puts its candidate window: just below the cursor.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let rect = cellRect(column: emulator.cursorColumn, y: inset + CGFloat(emulator.cursorRow) * cellSize.height, width: 1)
        guard let window else { return .zero }
        return window.convertToScreen(convert(rect, to: nil))
    }

    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
}

struct TerminalScreenView: NSViewRepresentable {
    @ObservedObject var controller: TerminalSessionController
    @Default(.terminalFontSize) private var fontSize
    var onFocusChange: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> TerminalNSView {
        let view = TerminalNSView(controller: controller)
        view.onFocusChange = onFocusChange
        return view
    }

    func updateNSView(_ view: TerminalNSView, context: Context) {
        view.applyFont(size: fontSize)
        view.onFocusChange = onFocusChange
        view.needsDisplay = true
    }
}
