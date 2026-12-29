//
//  TerminalKeyEncoder.swift
//  Notchyard
//
//  The bytes an xterm-style terminal sends for keys that are not plain text. Keys are identified
//  by their physical key code, so Control shortcuts and arrows work with every keyboard layout.
//

import Foundation

enum TerminalKey: Equatable {
    case up, down, right, left, home, end, pageUp, pageDown, forwardDelete
    case function(Int)
    case backspace, tab, enter, escape
}

struct TerminalKeyModifiers: OptionSet, Equatable {
    let rawValue: Int
    static let shift = TerminalKeyModifiers(rawValue: 1)
    static let option = TerminalKeyModifiers(rawValue: 2)
    static let control = TerminalKeyModifiers(rawValue: 4)
}

enum TerminalKeyEncoder {
    private static let escape: UInt8 = 0x1B

    /// The key for a macOS virtual key code (layout independent), if it is not plain text.
    static func key(forKeyCode code: UInt16) -> TerminalKey? {
        switch code {
        case 126: .up
        case 125: .down
        case 124: .right
        case 123: .left
        case 115: .home
        case 119: .end
        case 116: .pageUp
        case 121: .pageDown
        case 117: .forwardDelete
        case 51: .backspace
        case 48: .tab
        case 36, 76: .enter
        case 53: .escape
        case 122: .function(1)
        case 120: .function(2)
        case 99: .function(3)
        case 118: .function(4)
        case 96: .function(5)
        case 97: .function(6)
        case 98: .function(7)
        case 100: .function(8)
        case 101: .function(9)
        case 109: .function(10)
        case 103: .function(11)
        case 111: .function(12)
        default: nil
        }
    }

    static func sequence(for key: TerminalKey, modifiers: TerminalKeyModifiers, applicationCursorKeys: Bool) -> [UInt8] {
        // xterm's modifier parameter: 1 + shift + 2·option + 4·control.
        let parameter = 1 + modifiers.rawValue
        func cursor(_ final: Character) -> [UInt8] {
            if parameter > 1 { return csi("1;\(parameter)\(final)") }
            return applicationCursorKeys ? [escape, UInt8(ascii: "O"), final.asciiValue!] : csi(String(final))
        }
        func tilde(_ number: Int) -> [UInt8] {
            parameter > 1 ? csi("\(number);\(parameter)~") : csi("\(number)~")
        }
        switch key {
        case .up: return cursor("A")
        case .down: return cursor("B")
        case .right: return cursor("C")
        case .left: return cursor("D")
        case .home: return cursor("H")
        case .end: return cursor("F")
        case .pageUp: return tilde(5)
        case .pageDown: return tilde(6)
        case .forwardDelete: return tilde(3)
        case .function(let number):
            switch number {
            case 1...4:
                let final = Array("PQRS")[number - 1]
                return parameter > 1 ? csi("1;\(parameter)\(final)") : [escape, UInt8(ascii: "O"), final.asciiValue!]
            case 5: return tilde(15)
            case 6...10: return tilde(11 + number)
            case 11, 12: return tilde(12 + number)
            default: return []
            }
        case .backspace:
            let byte: UInt8 = modifiers.contains(.control) ? 0x08 : 0x7F
            return modifiers.contains(.option) ? [escape, byte] : [byte]
        case .tab:
            return modifiers.contains(.shift) ? csi("Z") : [0x09]
        case .enter:
            return modifiers.contains(.option) ? [escape, 0x0D] : [0x0D]
        case .escape:
            return [escape]
        }
    }

    /// The control character Control plus this physical key produces (Control-C is 0x03 on every
    /// layout), or nil for keys without one.
    static func controlByte(forKeyCode code: UInt16) -> UInt8? {
        let letters: [UInt16: Character] = [
            0: "a", 11: "b", 8: "c", 2: "d", 14: "e", 3: "f", 5: "g", 4: "h", 34: "i", 38: "j",
            40: "k", 37: "l", 46: "m", 45: "n", 31: "o", 35: "p", 12: "q", 15: "r", 1: "s", 17: "t",
            32: "u", 9: "v", 13: "w", 7: "x", 16: "y", 6: "z",
        ]
        if let letter = letters[code], let ascii = letter.asciiValue {
            return ascii - UInt8(ascii: "a") + 1
        }
        switch code {
        case 33: return 0x1B // [
        case 42: return 0x1C // \
        case 30: return 0x1D // ]
        case 22: return 0x1E // 6 (^)
        case 27, 44: return 0x1F // - and / (_)
        case 49, 19: return 0x00 // space and 2 (@)
        default: return nil
        }
    }

    /// Pasted text as the shell expects it: line breaks as carriage returns, wrapped in bracketed
    /// paste markers when the program asked for them (with any end marker inside removed).
    static func paste(_ text: String, bracketed: Bool) -> [UInt8] {
        var body = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        guard bracketed else { return Array(body.utf8) }
        body = body.replacingOccurrences(of: "\u{1B}[201~", with: "")
        return Array("\u{1B}[200~\(body)\u{1B}[201~".utf8)
    }

    /// An SGR mouse-wheel report (button 64 up, 65 down) at a 1-based cell.
    static func wheelReport(up: Bool, column: Int, row: Int) -> [UInt8] {
        csi("<\(up ? 64 : 65);\(column);\(row)M")
    }

    private static func csi(_ body: String) -> [UInt8] {
        [escape, UInt8(ascii: "[")] + Array(body.utf8)
    }
}
