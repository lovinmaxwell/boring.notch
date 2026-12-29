//
//  ClipboardFilter.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// A user-defined group for clipboard items ("Work", "Snippets"…). Items refer to it by id.
struct ClipboardCategory: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }

    /// Trimmed, single-line name, or nil when nothing is left.
    static func cleanedName(_ raw: String) -> String? {
        let name = raw.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return String(name.prefix(40))
    }
}

/// What kind of thing an item is, for the type filter. A text item that is only a colour
/// (`#ff8800`, `rgb(…)`) counts as a colour, not as text.
enum ClipboardContentType: String, CaseIterable, Identifiable, Sendable {
    case text, link, image, file, color

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: String(localized: "Text", comment: "Clipboard type filter")
        case .link: String(localized: "Links", comment: "Clipboard type filter")
        case .image: String(localized: "Images", comment: "Clipboard type filter")
        case .file: String(localized: "Files", comment: "Clipboard type filter")
        case .color: String(localized: "Colours", comment: "Clipboard type filter")
        }
    }

    var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc.on.doc"
        case .color: "paintpalette"
        }
    }
}

/// Which slice of the history to show besides the type filter.
enum ClipboardScope: Hashable, Sendable {
    case all
    case pinned
    case category(UUID)
}

/// Search text, type filter and scope, applied together.
struct ClipboardFilter: Equatable, Sendable {
    var query: String = ""
    var type: ClipboardContentType?
    var scope: ClipboardScope = .all

    var isActive: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || type != nil || scope != .all
    }

    /// Matching items, pinned first; otherwise the history's own (newest-first) order is kept.
    func apply(to items: [ClipboardItem], categories: [ClipboardCategory]) -> [ClipboardItem] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let namesByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let matches = items.filter { item in
            switch scope {
            case .all: break
            case .pinned: guard item.isPinned else { return false }
            case .category(let id): guard item.categoryIDs.contains(id) else { return false }
            }
            if let type, item.contentType != type { return false }
            guard !terms.isEmpty else { return true }
            let haystack = Self.searchableTexts(of: item, categoryNames: namesByID)
            return terms.allSatisfy { term in
                haystack.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
        return matches.filter(\.isPinned) + matches.filter { !$0.isPinned }
    }

    /// Everything a search term may match: the full text (not the truncated preview), the whole
    /// link, file names and paths, image dimensions, and the names of the item's categories.
    static func searchableTexts(of item: ClipboardItem, categoryNames: [UUID: String]) -> [String] {
        var texts: [String]
        switch item.kind {
        case .text(let string):
            texts = [string]
            if let color = item.detectedColor { texts.append(color.hexString) }
        case .link(let url):
            texts = [url.absoluteString]
        case .image:
            texts = [item.previewText]
        case .files(let refs):
            texts = refs.flatMap { [$0.name, $0.path] }
        }
        texts += item.categoryIDs.compactMap { categoryNames[$0] }
        return texts
    }
}
