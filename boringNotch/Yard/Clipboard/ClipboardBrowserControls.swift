//
//  ClipboardBrowserControls.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import SwiftUI

/// Search field, or the category-name field while one is being named. Shared by the notch tab
/// and the bottom strip.
struct ClipboardSearchField: View {
    @ObservedObject var model: ClipboardBrowserModel
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 5) {
            if let editor = model.editor {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.effectiveAccent)
                TextField(editorPrompt(editor), text: editorName)
                    .textFieldStyle(.plain)
                    .focused(focus)
                    .onSubmit { model.commitEditor() }
                    .onExitCommand { model.cancelEditor() }
                fieldButton("checkmark.circle.fill", help: String(localized: "Save", comment: "Clipboard category name field")) {
                    model.commitEditor()
                }
                fieldButton("xmark.circle.fill", help: String(localized: "Cancel", comment: "Clipboard category name field")) {
                    model.cancelEditor()
                }
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundStyle(.gray)
                TextField(String(localized: "Search", comment: "Clipboard search field placeholder"), text: $model.filter.query)
                    .textFieldStyle(.plain)
                    .focused(focus)
                    .onExitCommand { model.filter.query = "" }
                if !model.filter.query.isEmpty {
                    fieldButton("xmark.circle.fill", help: String(localized: "Clear Search", comment: "Clipboard search field")) {
                        model.filter.query = ""
                    }
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .onChange(of: model.editor != nil) { _, editing in
            if editing { focus.wrappedValue = true }
        }
    }

    private var editorName: Binding<String> {
        Binding(
            get: { model.editor?.name ?? "" },
            set: { model.editor?.name = $0 }
        )
    }

    private func editorPrompt(_ editor: ClipboardBrowserModel.CategoryEditor) -> String {
        switch editor.purpose {
        case .create: String(localized: "New category name", comment: "Clipboard category name field placeholder")
        case .rename: String(localized: "Category name", comment: "Clipboard category name field placeholder")
        }
    }

    private func fieldButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.gray)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A capsule toggle used for the type and category filters.
struct ClipboardFilterChip: View {
    let title: String
    var symbol: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let symbol { Image(systemName: symbol).font(.system(size: 9)) }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.85))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(isOn ? Color.effectiveAccent : Color.white.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Compact type filter for the notch: one menu instead of a row of chips.
struct ClipboardTypeMenu: View {
    @ObservedObject var model: ClipboardBrowserModel

    var body: some View {
        Menu {
            Button {
                model.filter.type = nil
            } label: {
                checkmarked(String(localized: "All Types", comment: "Clipboard type filter"), model.filter.type == nil)
            }
            Divider()
            ForEach(ClipboardContentType.allCases) { type in
                Button {
                    model.toggleType(type)
                } label: {
                    checkmarked(type.title, model.filter.type == type)
                }
            }
        } label: {
            menuLabel(
                symbol: model.filter.type?.symbolName ?? "line.3.horizontal.decrease",
                title: model.filter.type?.title ?? String(localized: "All Types", comment: "Clipboard type filter"),
                isOn: model.filter.type != nil)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Compact category filter for the notch, with creating, renaming and deleting categories.
struct ClipboardScopeMenu: View {
    @ObservedObject var model: ClipboardBrowserModel
    @ObservedObject var store: ClipboardStore

    var body: some View {
        Menu {
            Button {
                model.filter.scope = .all
            } label: {
                checkmarked(String(localized: "All Items", comment: "Clipboard category filter"), model.filter.scope == .all)
            }
            Button {
                model.toggleScope(.pinned)
            } label: {
                checkmarked(String(localized: "Pinned", comment: "Clipboard category filter"), model.filter.scope == .pinned)
            }
            if !store.categories.isEmpty {
                Divider()
                ForEach(store.categories) { category in
                    Button {
                        model.toggleScope(.category(category.id))
                    } label: {
                        checkmarked(category.name, model.filter.scope == .category(category.id))
                    }
                }
            }
            Divider()
            Button(String(localized: "New Category…", comment: "Clipboard category menu")) {
                model.beginNewCategory()
            }
            if case .category(let id) = model.filter.scope, let category = store.category(withID: id) {
                Button(String(localized: "Rename “\(category.name)”…", comment: "Clipboard category menu")) {
                    model.beginRename(category)
                }
                Button(String(localized: "Delete “\(category.name)”", comment: "Clipboard category menu"), role: .destructive) {
                    model.deleteCategory(id)
                }
            }
        } label: {
            menuLabel(symbol: scopeSymbol, title: scopeTitle, isOn: model.filter.scope != .all)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var scopeTitle: String {
        switch model.filter.scope {
        case .all: String(localized: "All Items", comment: "Clipboard category filter")
        case .pinned: String(localized: "Pinned", comment: "Clipboard category filter")
        case .category(let id): store.category(withID: id)?.name ?? ""
        }
    }

    private var scopeSymbol: String {
        switch model.filter.scope {
        case .all: "folder"
        case .pinned: "pin.fill"
        case .category: "folder.fill"
        }
    }
}

@ViewBuilder
private func checkmarked(_ title: String, _ isOn: Bool) -> some View {
    if isOn {
        Label(title, systemImage: "checkmark")
    } else {
        Text(title)
    }
}

private func menuLabel(symbol: String, title: String, isOn: Bool) -> some View {
    HStack(spacing: 3) {
        Image(systemName: symbol).font(.system(size: 9))
        Text(title).lineLimit(1)
    }
    .font(.system(size: 10, weight: .medium))
    .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.85))
    .padding(.horizontal, 8)
    .frame(height: 22)
    .background(Capsule().fill(isOn ? Color.effectiveAccent : Color.white.opacity(0.08)))
    .contentShape(Capsule())
}

/// Pin and category entries for an item's context menu.
struct ClipboardItemOrganizeMenu: View {
    let item: ClipboardItem
    @ObservedObject var model: ClipboardBrowserModel
    @ObservedObject var store: ClipboardStore

    var body: some View {
        Button(item.isPinned
               ? String(localized: "Unpin", comment: "Clipboard item context menu")
               : String(localized: "Pin", comment: "Clipboard item context menu")) {
            store.setPinned(!item.isPinned, for: item)
        }
        Menu(String(localized: "Categories", comment: "Clipboard item context menu")) {
            ForEach(store.categories) { category in
                let assigned = item.categoryIDs.contains(category.id)
                Button {
                    store.setCategory(category.id, assigned: !assigned, for: item)
                } label: {
                    checkmarked(category.name, assigned)
                }
            }
            if !store.categories.isEmpty { Divider() }
            Button(String(localized: "New Category…", comment: "Clipboard item context menu")) {
                model.beginNewCategory(assigningTo: item)
            }
        }
    }
}

/// Reports the window hosting a SwiftUI view.
struct ClipboardHostWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReaderView: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}
