//
//  MusicPlayingNext.swift
//  Notchyard
//
//  Reading the Music app's "Playing Next" list through Accessibility. The helper walks the
//  Music window and builds a small snapshot of the list's elements; the pure parser below turns
//  that snapshot into titles and artists. Shared by the helper (which reads) and the app (which
//  tests the parser and decodes the reply).
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The helper methods for the Apple Music "Playing Next" list. The app calls them only while the
/// feature is switched on and the list is on screen.
@objc protocol BoringNotchXPCMusicQueueProtocol {
    /// Replies a JSON-encoded `MusicPlayingNextReading`: song titles and artists only.
    func readMusicPlayingNext(with reply: @escaping (Data) -> Void)
    /// Opens the "Playing Next" side panel in the Music window, which the list is read from.
    func showMusicPlayingNext(with reply: @escaping (Bool) -> Void)
}

struct MusicPlayingNextItem: Codable, Equatable, Sendable {
    let title: String
    let artist: String
}

struct MusicPlayingNextReading: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case ok
        case notRunning
        case noAccessibility
        case noWindow
        case listHidden
        case unreadable
    }

    let status: Status
    let items: [MusicPlayingNextItem]

    init(status: Status, items: [MusicPlayingNextItem] = []) {
        self.status = status
        self.items = items
    }
}

/// A plain copy of one accessibility element: what the parser needs, nothing else.
struct AXNodeSnapshot: Equatable, Sendable {
    var role: String
    var identifier: String?
    /// The text of a text element (its value, or its description when it has no value).
    var text: String?
    /// For check boxes and toggles: whether it is on.
    var isOn: Bool?
    var children: [AXNodeSnapshot]

    init(role: String, identifier: String? = nil, text: String? = nil, isOn: Bool? = nil, children: [AXNodeSnapshot] = []) {
        self.role = role
        self.identifier = identifier
        self.text = text
        self.isOn = isOn
        self.children = children
    }
}

/// Finds and reads the list. Element identifiers are not translated, so the panel is found by
/// them rather than by visible text. They are Apple's internal names and can change with any
/// Music update; when they do the reading reports `listHidden` or `unreadable`, never a guess.
enum MusicPlayingNextParser {
    static let musicBundleIdentifier = "com.apple.Music"
    /// The side panel holding the list (Music on macOS 15 and later).
    static let containerIdentifier = "headerContainer"
    /// The AutoPlay switch at the top of that panel; a second way to recognise it.
    static let autoplayIdentifier = "autoplay"
    /// The mini player's button that opens and closes the panel.
    static let panelButtonIdentifier = "Music.miniPlayer.queueButton"
    /// The View menu item (⌥⌘U) that opens and closes the panel, matched by its shortcut.
    static let panelMenuShortcutCharacter = "U"
    static let panelMenuShortcutModifiers = 2 // kAXMenuItemModifierOption (⌘ is implied)

    static let maximumItems = 25
    static let maximumTextDepth = 8

    /// Layout roles worth searching for the panel. Lists and tables are skipped: the main song
    /// list can hold thousands of rows and never contains the panel.
    static func shouldSearchInside(role: String) -> Bool {
        ["AXWindow", "AXSplitGroup", "AXGroup", "AXLayoutArea", "AXTabGroup"].contains(role)
    }

    /// Whether an element is the panel. `childSignatures` are its direct children's role and
    /// identifier.
    static func isQueueContainer(role: String, identifier: String?, childSignatures: [(role: String, identifier: String?)]) -> Bool {
        guard role == "AXGroup" else { return false }
        if identifier == containerIdentifier { return true }
        return childSignatures.contains { $0.role == "AXCheckBox" && $0.identifier == autoplayIdentifier }
    }

    /// The songs in the panel's list, in order. Rows with fewer than two texts (section
    /// headings) are skipped.
    static func items(inQueueContainer container: AXNodeSnapshot) -> [MusicPlayingNextItem]? {
        guard let list = firstList(in: container) else { return nil }
        var rows = list.children.filter { $0.role == "AXRow" }
        if rows.isEmpty, list.role == "AXList" {
            rows = list.children
        }
        var result: [MusicPlayingNextItem] = []
        for row in rows {
            var texts: [String] = []
            collectTexts(in: row, depth: 0, into: &texts)
            let meaningful = texts.filter { !isDuration($0) }
            guard meaningful.count >= 2 else { continue }
            result.append(MusicPlayingNextItem(title: meaningful[0], artist: artistPart(of: meaningful[1])))
            if result.count >= maximumItems { break }
        }
        return result
    }

    static func reading(fromQueueContainer container: AXNodeSnapshot?) -> MusicPlayingNextReading {
        guard let container else { return MusicPlayingNextReading(status: .listHidden) }
        guard let items = items(inQueueContainer: container) else { return MusicPlayingNextReading(status: .unreadable) }
        return MusicPlayingNextReading(status: .ok, items: items)
    }

    private static func firstList(in node: AXNodeSnapshot) -> AXNodeSnapshot? {
        var queue = node.children[...]
        while let next = queue.popFirst() {
            if ["AXTable", "AXOutline", "AXList"].contains(next.role) { return next }
            queue.append(contentsOf: next.children)
        }
        return nil
    }

    private static func collectTexts(in node: AXNodeSnapshot, depth: Int, into texts: inout [String]) {
        guard depth <= maximumTextDepth else { return }
        if node.role == "AXStaticText" || node.role == "AXTextField",
           let text = node.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
           texts.last != text {
            texts.append(text)
        }
        for child in node.children {
            collectTexts(in: child, depth: depth + 1, into: &texts)
        }
    }

    /// "3:45" or "1:02:03" (a song may well be called "1999", so bare numbers stay).
    static func isDuration(_ text: String) -> Bool {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }

    /// The artist from an "Artist — Album" line.
    static func artistPart(of line: String) -> String {
        guard let range = line.range(of: " — ") else { return line }
        return String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
    }
}

/// The songs after the current one. When the list starts with songs already played or with the
/// current song, those are dropped; when the current song is not in it, the list is kept as read.
enum MusicPlayingNextFilter {
    static func upcoming(_ items: [MusicPlayingNextItem], currentTitle: String, currentArtist: String) -> [MusicPlayingNextItem] {
        let title = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return items }
        let artist = currentArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches: (MusicPlayingNextItem) -> Bool = { item in
            guard item.title.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame else { return false }
            return artist.isEmpty || item.artist.isEmpty
                || item.artist.localizedCaseInsensitiveContains(artist)
                || artist.localizedCaseInsensitiveContains(item.artist)
        }
        guard let index = items.firstIndex(where: matches) else { return items }
        return Array(items[(index + 1)...])
    }
}
