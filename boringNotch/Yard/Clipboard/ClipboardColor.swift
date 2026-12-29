//
//  ClipboardColor.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation
import SwiftUI

/// A colour spelled out by a copied string: CSS-style hex, `rgb()`/`rgba()` or `hsl()`/`hsla()`.
/// Components are 0…1.
struct ClipboardColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }

    /// `#RRGGBB`, or `#RRGGBBAA` when not opaque.
    var hexString: String {
        func byte(_ value: Double) -> String { String(format: "%02X", Int((value * 255).rounded())) }
        let rgb = "#" + byte(red) + byte(green) + byte(blue)
        return alpha < 1 ? rgb + byte(alpha) : rgb
    }

    /// Long strings are never colours; checking the length first keeps a pasted novel cheap.
    private static let maxLength = 64

    /// Parses the whole string (surrounding whitespace allowed) as one colour, or returns nil.
    static func parse(_ raw: String) -> ClipboardColor? {
        guard raw.utf8.count <= maxLength * 2 else { return nil }
        let string = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !string.isEmpty, string.count <= maxLength else { return nil }
        if string.hasPrefix("#") { return parseHex(String(string.dropFirst())) }
        for (prefix, isHSL) in [("rgba(", false), ("rgb(", false), ("hsla(", true), ("hsl(", true)]
        where string.hasPrefix(prefix) && string.hasSuffix(")") {
            let body = String(string.dropFirst(prefix.count).dropLast())
            return isHSL ? parseHSL(body) : parseRGB(body)
        }
        return nil
    }

    // MARK: - Hex

    private static func parseHex(_ digits: String) -> ClipboardColor? {
        guard [3, 4, 6, 8].contains(digits.count),
              digits.allSatisfy(\.isHexDigit),
              let value = UInt64(digits, radix: 16) else { return nil }
        let short = digits.count <= 4
        let count = short ? digits.count : digits.count / 2
        let bits = short ? 4 : 8
        let maxComponent = Double((1 << bits) - 1)
        let components = (0..<count).map { index -> Double in
            let shift = UInt64((count - 1 - index) * bits)
            return Double((value >> shift) & UInt64((1 << bits) - 1)) / maxComponent
        }
        return ClipboardColor(
            red: components[0], green: components[1], blue: components[2],
            alpha: components.count == 4 ? components[3] : 1)
    }

    // MARK: - Functional notation

    /// Splits `255, 0, 0, 0.5` and `255 0 0 / 50%` alike into the colour components and the
    /// optional alpha.
    private static func arguments(_ body: String) -> (components: [String], alpha: String?)? {
        let parts = body.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let separators = CharacterSet(charactersIn: ", ").union(.whitespaces)
        let tokens = parts[0].components(separatedBy: separators).filter { !$0.isEmpty }
        if parts.count == 2 {
            let alpha = parts[1].trimmingCharacters(in: .whitespaces)
            guard tokens.count == 3, !alpha.isEmpty, !parts[0].contains(",") else { return nil }
            return (tokens, alpha)
        }
        switch tokens.count {
        case 3: return (tokens, nil)
        case 4: return (Array(tokens.prefix(3)), tokens[3])
        default: return nil
        }
    }

    /// A number, or a percentage of `percentScale`; nil if it is not a finite number.
    private static func number(_ token: String, percentScale: Double) -> Double? {
        if token.hasSuffix("%") {
            guard let value = Double(token.dropLast()), value.isFinite else { return nil }
            return value / 100 * percentScale
        }
        guard let value = Double(token), value.isFinite else { return nil }
        return value
    }

    private static func alpha(_ token: String?) -> Double? {
        guard let token else { return 1 }
        guard let value = number(token, percentScale: 1), (0...1).contains(value) else { return nil }
        return value
    }

    private static func parseRGB(_ body: String) -> ClipboardColor? {
        guard let (tokens, alphaToken) = arguments(body), let alpha = alpha(alphaToken) else { return nil }
        let channels = tokens.compactMap { number($0, percentScale: 255) }
        guard channels.count == 3, channels.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return ClipboardColor(
            red: channels[0] / 255, green: channels[1] / 255, blue: channels[2] / 255, alpha: alpha)
    }

    private static func parseHSL(_ body: String) -> ClipboardColor? {
        guard let (tokens, alphaToken) = arguments(body), let alpha = alpha(alphaToken) else { return nil }
        let hueToken = tokens[0].hasSuffix("deg") ? String(tokens[0].dropLast(3)) : tokens[0]
        guard let hue = Double(hueToken), hue.isFinite,
              let saturation = number(tokens[1], percentScale: 100),
              let lightness = number(tokens[2], percentScale: 100),
              (0...100).contains(saturation), (0...100).contains(lightness) else { return nil }

        // Standard HSL → RGB.
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        let s = saturation / 100
        let l = lightness / 100
        func channel(_ offset: Double) -> Double {
            let k = (offset + h * 12).truncatingRemainder(dividingBy: 12)
            let a = s * min(l, 1 - l)
            return l - a * max(-1, min(k - 3, 9 - k, 1))
        }
        return ClipboardColor(red: channel(0), green: channel(8), blue: channel(4), alpha: alpha)
    }
}
