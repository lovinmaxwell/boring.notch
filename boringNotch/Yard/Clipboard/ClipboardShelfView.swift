//
//  ClipboardShelfView.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The bottom strip: the clipboard history as one horizontal row along the bottom of the
/// screen, with search, type and category chips, and keyboard selection.
struct ClipboardShelfView: View {
    @ObservedObject var model: ClipboardBrowserModel
    @ObservedObject var store: ClipboardStore
    let onActivate: (ClipboardItem) -> Void
    let onClose: () -> Void

    @FocusState private var searchFocused: Bool

    static let cardWidth: CGFloat = 168

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbar
            strip
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.black.opacity(0.94))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { searchFocused = true }
        .onChange(of: model.focusRequest) { _, _ in searchFocused = true }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 6) {
            ClipboardSearchField(model: model, focus: $searchFocused)
                .frame(width: 220)

            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(ClipboardContentType.allCases) { type in
                        ClipboardFilterChip(
                            title: type.title, symbol: type.symbolName,
                            isOn: model.filter.type == type
                        ) { model.toggleType(type) }
                    }

                    Divider().frame(height: 14).overlay(Color.white.opacity(0.2))

                    ClipboardFilterChip(
                        title: String(localized: "Pinned", comment: "Clipboard category filter"),
                        symbol: "pin.fill", isOn: model.filter.scope == .pinned
                    ) { model.toggleScope(.pinned) }

                    ForEach(store.categories) { category in
                        ClipboardFilterChip(
                            title: category.name, symbol: "folder",
                            isOn: model.filter.scope == .category(category.id)
                        ) { model.toggleScope(.category(category.id)) }
                        .contextMenu {
                            Button(String(localized: "Rename…", comment: "Clipboard category chip menu")) {
                                model.beginRename(category)
                            }
                            Button(String(localized: "Delete", comment: "Clipboard category chip menu"), role: .destructive) {
                                model.deleteCategory(category.id)
                            }
                        }
                    }

                    Button {
                        model.beginNewCategory()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "New Category", comment: "Clipboard bottom strip button"))
                }
            }
            .scrollIndicators(.never)

            Spacer(minLength: 8)

            Text(hint)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.4))
                .lineLimit(1)
                .fixedSize()

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.gray)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Close (Esc)", comment: "Clipboard bottom strip close button"))
        }
    }

    private var hint: String {
        ClipboardActionService.pastesOnSelect
            ? String(localized: "← → select · ↩ paste · ⌘1–9", comment: "Clipboard bottom strip keyboard hint")
            : String(localized: "← → select · ↩ copy · ⌘1–9", comment: "Clipboard bottom strip keyboard hint")
    }

    // MARK: Strip

    @ViewBuilder
    private var strip: some View {
        let items = model.visibleItems
        if items.isEmpty {
            Text(store.isEmpty
                 ? String(localized: "Copied items will appear here", comment: "Clipboard empty state")
                 : String(localized: "No matching items", comment: "Clipboard search empty state"))
                .font(.system(.title3, design: .rounded).weight(.medium))
                .foregroundStyle(.gray)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let selectedID = model.selectedItem?.id
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            ClipboardItemCard(
                                item: item, width: Self.cardWidth, model: model, store: store,
                                isSelected: item.id == selectedID,
                                number: index < 9 ? index + 1 : nil,
                                onActivate: onActivate)
                            .id(item.id)
                        }
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
        }
    }
}
