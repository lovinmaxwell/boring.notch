//
//  QuickNoteText.swift
//  Notchyard
//
//  Rich-text helpers for quick notes: RTF round trips, titles, and the formatting commands
//  (bold, italic, bullet and numbered lists, checkboxes) applied to an attributed string.
//

import AppKit
import Foundation

enum QuickNoteText {
    static let unchecked: Character = "\u{2610}"
    static let checked: Character = "\u{2611}"
    static let bodyFont = NSFont.systemFont(ofSize: 14)

    // MARK: - Storage

    /// RTF without colours, so the note reads well on light and dark backgrounds.
    static func rtfData(from text: NSAttributedString) -> Data {
        let copy = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: copy.length)
        copy.removeAttribute(.foregroundColor, range: whole)
        copy.removeAttribute(.backgroundColor, range: whole)
        return (try? copy.data(from: whole, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])) ?? Data()
    }

    static func attributed(fromRTF data: Data) -> NSAttributedString {
        guard !data.isEmpty,
              let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        else { return NSAttributedString() }
        return text
    }

    static func attributed(plain: String) -> NSAttributedString {
        NSAttributedString(string: plain, attributes: [.font: bodyFont])
    }

    // MARK: - Titles

    /// Strips a list marker ("\t•\t", "\t3.\t") or a checkbox from the start of a line.
    static func strippingMarkers(_ line: String) -> String {
        var rest = Substring(line)
        if rest.hasPrefix("\t"), let end = rest.dropFirst().firstIndex(of: "\t") {
            rest = rest[rest.index(after: end)...]
        }
        rest = rest.drop { $0 == " " }
        if let first = rest.first, first == unchecked || first == checked {
            rest = rest.dropFirst().drop { $0 == " " }
        }
        return String(rest).trimmingCharacters(in: .whitespaces)
    }

    static func title(of plain: String) -> String? {
        plain.split(whereSeparator: \.isNewline)
            .lazy
            .map { strippingMarkers(String($0)) }
            .first { !$0.isEmpty }
    }

    static func snippet(of plain: String) -> String {
        let lines = plain.split(whereSeparator: \.isNewline).map { strippingMarkers(String($0)) }.filter { !$0.isEmpty }
        return lines.dropFirst().joined(separator: " ")
    }

    // MARK: - Preview

    /// One line of a note as the notch shows it.
    struct PreviewLine: Equatable {
        var text: String
        /// "•" or "3." for list items.
        var marker: String?
        /// nil when the line has no checkbox, otherwise whether it is ticked.
        var isChecked: Bool?
        /// UTF-16 offset of the checkbox character in the note's text.
        var checkboxOffset: Int?
    }

    static func previewLines(of plain: String) -> [PreviewLine] {
        var lines: [PreviewLine] = []
        var offset = 0
        for raw in plain.components(separatedBy: "\n") {
            defer { offset += (raw as NSString).length + 1 }
            var rest = Substring(raw)
            var line = PreviewLine(text: "")
            if rest.hasPrefix("\t"), let end = rest.dropFirst().firstIndex(of: "\t") {
                line.marker = String(rest[rest.index(after: rest.startIndex)..<end])
                rest = rest[rest.index(after: end)...]
            }
            let spaces = rest.prefix { $0 == " " }
            rest = rest.dropFirst(spaces.count)
            if let first = rest.first, first == unchecked || first == checked {
                line.isChecked = first == checked
                let prefix = raw.utf16.count - String(rest).utf16.count
                line.checkboxOffset = offset + prefix
                rest = rest.dropFirst().drop { $0 == " " }
            }
            line.text = String(rest)
            lines.append(line)
        }
        while let last = lines.last, last.text.isEmpty, last.isChecked == nil, last.marker == nil { lines.removeLast() }
        return lines
    }

    // MARK: - Paragraphs

    /// Ranges of the paragraphs touched by `range` (without their line breaks).
    static func paragraphRanges(in string: NSString, touching range: NSRange) -> [NSRange] {
        let clamped = NSRange(location: min(range.location, string.length), length: min(range.length, max(0, string.length - range.location)))
        var result: [NSRange] = []
        var location = string.paragraphRange(for: NSRange(location: clamped.location, length: 0)).location
        repeat {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            var contentEnd = 0
            string.getParagraphStart(nil, end: nil, contentsEnd: &contentEnd, for: paragraph)
            result.append(NSRange(location: paragraph.location, length: contentEnd - paragraph.location))
            location = NSMaxRange(paragraph)
        } while location < NSMaxRange(clamped) && location < string.length
        return result
    }

    // MARK: - Checkboxes

    /// Turns ☐ into ☑ (or back) when `index` is on a checkbox character. Returns whether it did.
    @discardableResult
    static func toggleCheckbox(at index: Int, in text: NSMutableAttributedString) -> Bool {
        let string = text.string as NSString
        guard index >= 0, index < string.length else { return false }
        let character = string.substring(with: NSRange(location: index, length: 1))
        let replacement: String
        switch character {
        case String(unchecked): replacement = String(checked)
        case String(checked): replacement = String(unchecked)
        default: return false
        }
        text.replaceCharacters(in: NSRange(location: index, length: 1), with: replacement)
        return true
    }

    /// Adds a checkbox to each paragraph in `range`, or removes them when every paragraph has one.
    /// Returns the selection adjusted for the inserted or removed characters.
    static func toggleChecklist(in text: NSMutableAttributedString, range: NSRange) -> NSRange {
        let prefixLength = 2 // "☐ "
        let paragraphs = paragraphRanges(in: text.string as NSString, touching: range)
        let allChecklist = paragraphs.allSatisfy { checkboxPrefixLocation(in: text, paragraph: $0) != nil }
        var delta = 0
        var firstDelta = 0
        for (offset, paragraph) in paragraphs.enumerated() {
            let shifted = NSRange(location: paragraph.location + delta, length: paragraph.length)
            if allChecklist {
                guard let location = checkboxPrefixLocation(in: text, paragraph: shifted) else { continue }
                let length = min(prefixLength, NSMaxRange(shifted) - location)
                text.deleteCharacters(in: NSRange(location: location, length: length))
                delta -= length
                if offset == 0 { firstDelta = -length }
            } else if checkboxPrefixLocation(in: text, paragraph: shifted) == nil {
                let attributes = text.length > 0 ? text.attributes(at: min(shifted.location, text.length - 1), effectiveRange: nil) : [.font: bodyFont]
                let insertAt = shifted.location + listMarkerLength(in: text, paragraph: shifted)
                text.insert(NSAttributedString(string: "\(unchecked) ", attributes: attributes), at: insertAt)
                delta += prefixLength
                if offset == 0 { firstDelta = prefixLength }
            }
        }
        let location = max(0, range.location + firstDelta)
        return NSRange(location: location, length: max(0, range.length + delta - firstDelta))
    }

    private static func checkboxPrefixLocation(in text: NSAttributedString, paragraph: NSRange) -> Int? {
        let string = text.string as NSString
        let location = paragraph.location + listMarkerLength(in: text, paragraph: paragraph)
        guard location < NSMaxRange(paragraph) else { return nil }
        let character = string.substring(with: NSRange(location: location, length: 1))
        return character == String(unchecked) || character == String(checked) ? location : nil
    }

    // MARK: - Lists

    enum ListStyle {
        case bullet
        case numbered

        var markerFormat: NSTextList.MarkerFormat {
            self == .bullet ? .disc : NSTextList.MarkerFormat(rawValue: "{decimal}.")
        }
    }

    /// Length of a list marker ("\t•\t") at the start of a paragraph that is in a list.
    private static func listMarkerLength(in text: NSAttributedString, paragraph: NSRange) -> Int {
        guard paragraph.length > 0,
              let style = text.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle,
              !style.textLists.isEmpty else { return 0 }
        let string = text.string as NSString
        let content = string.substring(with: paragraph)
        guard content.hasPrefix("\t"), let end = content.dropFirst().firstIndex(of: "\t") else { return 0 }
        return content.distance(from: content.startIndex, to: end) + 1
    }

    /// Puts the paragraphs in `range` in a list, or takes them out when they already are in
    /// one of that style. Returns the adjusted selection.
    static func toggleList(_ style: ListStyle, in text: NSMutableAttributedString, range: NSRange) -> NSRange {
        let paragraphs = paragraphRanges(in: text.string as NSString, touching: range)
        let inThisList = paragraphs.allSatisfy { paragraph in
            guard paragraph.location < text.length,
                  let existing = text.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
            else { return false }
            return existing.textLists.first?.markerFormat == style.markerFormat
        }
        let list = NSTextList(markerFormat: style.markerFormat, options: 0)
        var delta = 0
        var firstDelta = 0
        for (offset, paragraph) in paragraphs.enumerated() {
            var shifted = NSRange(location: paragraph.location + delta, length: paragraph.length)
            let oldMarker = listMarkerLength(in: text, paragraph: shifted)
            if oldMarker > 0 {
                text.deleteCharacters(in: NSRange(location: shifted.location, length: oldMarker))
                delta -= oldMarker
                shifted.length -= oldMarker
                if offset == 0 { firstDelta -= oldMarker }
            }
            let paragraphStyle = ((shifted.location < text.length
                ? text.attribute(.paragraphStyle, at: shifted.location, effectiveRange: nil) as? NSParagraphStyle
                : nil) ?? .default).mutableCopy() as! NSMutableParagraphStyle
            if inThisList {
                paragraphStyle.textLists = []
                paragraphStyle.headIndent = 0
                paragraphStyle.firstLineHeadIndent = 0
            } else {
                paragraphStyle.textLists = [list]
                paragraphStyle.headIndent = 28
                paragraphStyle.firstLineHeadIndent = 0
                paragraphStyle.tabStops = [NSTextTab(textAlignment: .natural, location: 12), NSTextTab(textAlignment: .natural, location: 28)]
                let marker = "\t\(list.marker(forItemNumber: offset + 1))\t"
                let attributes = shifted.location < text.length ? text.attributes(at: shifted.location, effectiveRange: nil) : [.font: bodyFont]
                text.insert(NSAttributedString(string: marker, attributes: attributes), at: shifted.location)
                let length = (marker as NSString).length
                delta += length
                shifted.length += length
                if offset == 0 { firstDelta += length }
            }
            let styledRange = NSRange(location: shifted.location, length: max(shifted.length, 0))
            if styledRange.length > 0 {
                text.addAttribute(.paragraphStyle, value: paragraphStyle, range: styledRange)
            }
        }
        let location = max(0, range.location + firstDelta)
        return NSRange(location: location, length: max(0, range.length + delta - firstDelta))
    }

    // MARK: - Bold and italic

    /// Adds `trait` to every font in `range`, or removes it when all of them already have it.
    static func toggleTrait(_ trait: NSFontTraitMask, in text: NSMutableAttributedString, range: NSRange) {
        guard range.length > 0 else { return }
        let manager = NSFontManager.shared
        var allHave = true
        text.enumerateAttribute(.font, in: range) { value, _, _ in
            let font = (value as? NSFont) ?? bodyFont
            if !manager.traits(of: font).contains(trait) { allHave = false }
        }
        text.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = (value as? NSFont) ?? bodyFont
            let converted = allHave ? manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait)
            text.addAttribute(.font, value: converted, range: subrange)
        }
    }
}
