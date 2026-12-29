//
//  DockSettingsView.swift
//  boringNotch
//
//  Created by nahel belmadani on 19/03/2026.
//
//  Settings for the Dock tab (PR 1109): websites pinned for quick access.
//

import Defaults
import SwiftUI

struct DockSettingsView: View {
    @Default(.showDock) private var showDock
    @Default(.dockMaxItemsPerColumn) private var maxItemsPerColumn
    @Default(.dockItems) private var dockItems

    @State private var selectedItemID: DockItem.ID?
    @State private var editor: DockItemEditor.Mode?

    private var selectedIndex: Int? {
        selectedItemID.flatMap { id in dockItems.firstIndex { $0.id == id } }
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showDock) {
                    Text("Show Dock")
                }
                .settingsSearchAnchor(SearchKey.showDock)

                Defaults.Toggle(key: .showDockLabels) {
                    Text("Show Dock labels")
                }
                .disabled(!showDock)
                .settingsSearchAnchor(SearchKey.showDockLabels)

                Stepper(value: $maxItemsPerColumn, in: 2...5) {
                    HStack {
                        Text("Max items per column")
                        Spacer()
                        Text("\(maxItemsPerColumn)")
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!showDock)
                .settingsSearchAnchor(SearchKey.maxItemsPerColumn)
            } header: {
                Text("Dock")
            } footer: {
                Text("Icons are downloaded from the websites you add.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                itemList
                    .settingsSearchAnchor(SearchKey.dockItems)
            } header: {
                HStack(spacing: 0) {
                    Text("Dock items")
                    if !dockItems.isEmpty {
                        Text(" – \(dockItems.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .sheet(item: $editor) { mode in
            DockItemEditor(mode: mode) { item in
                if let index = dockItems.firstIndex(where: { $0.id == item.id }) {
                    dockItems[index] = item
                } else {
                    dockItems.append(item)
                }
                selectedItemID = item.id
            }
        }
    }

    private var itemList: some View {
        List(selection: $selectedItemID) {
            ForEach(dockItems) { item in
                HStack {
                    DockFaviconImage(url: item.imageURL, size: 18)
                    Text(item.name)
                    Spacer()
                    Text(item.url.host ?? "")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(item.id)
            }
            .onMove { dockItems.move(fromOffsets: $0, toOffset: $1) }
        }
        .safeAreaPadding(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
        .frame(minHeight: 120)
        .actionBar {
            HStack(spacing: 5) {
                actionButton("plus", label: "Add") {
                    editor = .add
                }
                Divider()
                actionButton("minus", label: "Remove") {
                    if let index = selectedIndex {
                        dockItems.remove(at: index)
                        selectedItemID = nil
                    }
                }
                .disabled(selectedIndex == nil)
                Divider()
                actionButton("pencil", label: "Edit") {
                    if let index = selectedIndex {
                        editor = .edit(dockItems[index])
                    }
                }
                .disabled(selectedIndex == nil)
                Divider()
                actionButton("arrow.up", label: "Reorder Up") {
                    if let index = selectedIndex, index > 0 {
                        dockItems.swapAt(index, index - 1)
                    }
                }
                .disabled((selectedIndex ?? 0) == 0)
                actionButton("arrow.down", label: "Reorder Down") {
                    if let index = selectedIndex, index < dockItems.count - 1 {
                        dockItems.swapAt(index, index + 1)
                    }
                }
                .disabled(selectedIndex.map { $0 >= dockItems.count - 1 } ?? true)
            }
        }
        .controlSize(.small)
        .buttonStyle(PlainButtonStyle())
        .overlay {
            if dockItems.isEmpty {
                Text("No dock item yet")
                    .foregroundStyle(Color(.secondaryLabelColor))
                    .padding(.bottom, 22)
            }
        }
    }

    private func actionButton(
        _ systemImage: String, label: LocalizedStringKey, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
    }
}

/// Sheet for adding or editing one website. Typing a URL looks up the site's icon after a pause.
private struct DockItemEditor: View {
    enum Mode: Identifiable {
        case add
        case edit(DockItem)

        var id: String {
            switch self {
            case .add: "add"
            case .edit(let item): item.id.uuidString
            }
        }
    }

    let mode: Mode
    let onSave: (DockItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var imageURL = ""
    @State private var didLoad = false

    private var editedItem: DockItem? {
        if case .edit(let item) = mode { return item }
        return nil
    }

    private var parsedURL: URL? { Self.webURL(from: url) }

    private var parsedImageURL: URL?? {
        let trimmed = imageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .some(nil) }
        return Self.webURL(from: trimmed).map { .some($0) }
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text(editedItem == nil ? "Add new dock item" : "Edit dock item")
                .font(.largeTitle.bold())
                .padding(.vertical)
            DockFaviconImage(url: parsedImageURL ?? nil, size: 50, cornerRadius: 12)
            TextField("Name", text: $name)
            TextField("URL", text: $url)
            TextField("Image URL", text: $imageURL)
                .padding(.bottom)
            HStack {
                Button {
                    dismiss()
                } label: {
                    Text("Cancel")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                Button {
                    guard let pageURL = parsedURL, let icon = parsedImageURL else { return }
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(DockItem(
                        id: editedItem?.id ?? UUID(),
                        name: trimmedName.isEmpty ? (pageURL.host ?? pageURL.absoluteString) : trimmedName,
                        url: pageURL,
                        imageURL: icon
                    ))
                    dismiss()
                } label: {
                    Text(editedItem == nil ? "Add" : "Save")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .buttonStyle(BorderedProminentButtonStyle())
                .disabled(parsedURL == nil || parsedImageURL == nil)
            }
        }
        .textFieldStyle(RoundedBorderTextFieldStyle())
        .controlSize(.extraLarge)
        .padding()
        .frame(width: 420)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            if let item = editedItem {
                name = item.name
                url = item.url.absoluteString
                imageURL = item.imageURL?.absoluteString ?? ""
            }
        }
        .task(id: url) {
            // Skip the initial value of an edited item so its chosen icon is kept.
            guard let pageURL = parsedURL, pageURL != editedItem?.url else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let icon = await DockFavicon.resolveIconURL(for: pageURL),
                  !Task.isCancelled
            else { return }
            imageURL = icon.absoluteString
        }
    }

    /// Accepts "example.com" as https://example.com; only http(s) links are allowed.
    private static func webURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme), DockFavicon.isWebURL(url) else { return nil }
        return url
    }
}

extension DockSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case showDock
        case showDockLabels
        case maxItemsPerColumn
        case dockItems

        static let tab = SettingsTab.dock

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showDock: .init("Show Dock", section: "Dock", keywords: ["Websites", "Bookmarks"])
            case .showDockLabels: .init("Show Dock labels", section: "Dock")
            case .maxItemsPerColumn: .init("Max items per column", section: "Dock")
            case .dockItems: .init("Dock items", keywords: ["Websites", "Bookmarks", "Favicon"])
            }
        }
    }
}
