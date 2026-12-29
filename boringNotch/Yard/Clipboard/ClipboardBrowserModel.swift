//
//  ClipboardBrowserModel.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Combine
import Foundation

/// Search, filters, keyboard selection and the inline category-name editor of one clipboard
/// surface (the notch tab or the bottom strip). Each surface has its own.
@MainActor
final class ClipboardBrowserModel: ObservableObject {
    /// Inline text field that names a new category or renames one.
    struct CategoryEditor: Equatable {
        enum Purpose: Equatable {
            /// Creates a category, and assigns it to the item if one is given.
            case create(assignTo: UUID?)
            case rename(UUID)
        }

        var purpose: Purpose
        var name: String
    }

    @Published var filter = ClipboardFilter()
    @Published var selectedID: UUID?
    @Published var editor: CategoryEditor?
    /// Bumped to ask the surface to focus its search field.
    @Published private(set) var focusRequest = 0

    let store: ClipboardStore

    init(store: ClipboardStore) {
        self.store = store
    }

    var visibleItems: [ClipboardItem] {
        filter.apply(to: store.items, categories: store.categories)
    }

    func requestSearchFocus() { focusRequest += 1 }

    /// Back to the full history with the newest (or first pinned) item selected.
    func reset() {
        filter = ClipboardFilter()
        editor = nil
        selectedID = visibleItems.first?.id
    }

    // MARK: Selection

    /// The selected item if it is still visible, else the first visible item.
    var selectedIndex: Int? {
        let items = visibleItems
        guard !items.isEmpty else { return nil }
        return items.firstIndex { $0.id == selectedID } ?? 0
    }

    var selectedItem: ClipboardItem? {
        selectedIndex.map { visibleItems[$0] }
    }

    func moveSelection(by delta: Int) {
        let items = visibleItems
        guard let next = ClipboardShelfKey.index(from: selectedIndex, movedBy: delta, count: items.count) else { return }
        selectedID = items[next].id
    }

    func selectEdge(last: Bool) {
        let items = visibleItems
        selectedID = last ? items.last?.id : items.first?.id
    }

    func item(atNumber number: Int) -> ClipboardItem? {
        let items = visibleItems
        guard number >= 1, number <= items.count else { return nil }
        return items[number - 1]
    }

    // MARK: Filters

    func toggleType(_ type: ClipboardContentType) {
        filter.type = filter.type == type ? nil : type
    }

    func toggleScope(_ scope: ClipboardScope) {
        filter.scope = filter.scope == scope ? .all : scope
    }

    // MARK: Category editor

    func beginNewCategory(assigningTo item: ClipboardItem? = nil) {
        editor = CategoryEditor(purpose: .create(assignTo: item?.id), name: "")
    }

    func beginRename(_ category: ClipboardCategory) {
        editor = CategoryEditor(purpose: .rename(category.id), name: category.name)
    }

    func cancelEditor() { editor = nil }

    /// Applies the editor. A new category becomes the active scope unless it was made for an item.
    func commitEditor() {
        guard let editor else { return }
        self.editor = nil
        switch editor.purpose {
        case .create(let itemID):
            guard let category = store.createCategory(named: editor.name) else { return }
            if let itemID, let item = store.items.first(where: { $0.id == itemID }) {
                store.setCategory(category.id, assigned: true, for: item)
            } else {
                filter.scope = .category(category.id)
            }
        case .rename(let id):
            store.renameCategory(id, to: editor.name)
        }
    }

    func deleteCategory(_ id: UUID) {
        if filter.scope == .category(id) { filter.scope = .all }
        store.deleteCategory(id)
    }
}

/// What a key press does in the bottom strip.
enum ClipboardShelfKey: Equatable {
    case moveLeft
    case moveRight
    case first
    case last
    /// Return: paste (or copy) the selected item.
    case activateSelection
    /// ⌘1…⌘9: paste (or copy) the item with that number.
    case activateNumber(Int)
    case close

    private enum KeyCode {
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let escape: UInt16 = 53
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let home: UInt16 = 115
        static let end: UInt16 = 119
    }

    /// Nil for keys the strip leaves to the search field (typing, ⌘A, ⌘V…).
    static func action(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        charactersIgnoringModifiers: String?
    ) -> ClipboardShelfKey? {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        switch keyCode {
        case KeyCode.escape:
            return .close
        case KeyCode.returnKey, KeyCode.keypadEnter:
            return flags.isEmpty ? .activateSelection : nil
        case KeyCode.left:
            if flags.isEmpty { return .moveLeft }
            return flags == .command ? .first : nil
        case KeyCode.right:
            if flags.isEmpty { return .moveRight }
            return flags == .command ? .last : nil
        case KeyCode.home:
            return flags.isEmpty ? .first : nil
        case KeyCode.end:
            return flags.isEmpty ? .last : nil
        default:
            guard flags == .command,
                  let characters = charactersIgnoringModifiers, characters.count == 1,
                  let digit = Int(characters), (1...9).contains(digit) else { return nil }
            return .activateNumber(digit)
        }
    }

    /// Moves within `0..<count`, stopping at the ends. Nil when there is nothing to select.
    static func index(from current: Int?, movedBy delta: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return delta < 0 ? count - 1 : 0 }
        return min(max(current + delta, 0), count - 1)
    }
}
