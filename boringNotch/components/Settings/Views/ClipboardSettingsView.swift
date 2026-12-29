//
//  ClipboardSettingsView.swift
//  boringNotch
//
//  Clipboard history settings from PR 1449, moved out of the old single-file
//  SettingsView into its own settings tab.
//

import Defaults
import KeyboardShortcuts
import SwiftUI

struct ClipboardSettings: View {
    @Default(.clipboardHistoryEnabled) var historyEnabled: Bool
    @Default(.clipboardHistoryLimit) var historyLimit: Int
    @Default(.clipboardPasteOnClick) var pasteOnClick: Bool
    @State private var isAccessibilityAuthorized = true
    @ObservedObject private var store = ClipboardStore.shared

    @State private var blobBytes: Int = 0
    @State private var newCategoryName = ""

    private var storageDescription: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(blobBytes))
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .clipboardHistoryEnabled) {
                    Text("Enable clipboard history")
                }
                .settingsSearchAnchor(SearchKey.enableHistory)

                Picker("Items to keep", selection: $historyLimit) {
                    Text("20").tag(20)
                    Text("50").tag(50)
                    Text("100").tag(100)
                    Text("200").tag(200)
                }
                .pickerStyle(.menu)
                .disabled(!historyEnabled)
                .settingsSearchAnchor(SearchKey.itemsToKeep)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(store.items.count) items stored")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text("Images on disk: \(storageDescription)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Clear History", role: .destructive) {
                        // Everything, pinned items included; the notch's Clear keeps pins.
                        ClipboardActionService.clearAll()
                        refreshStorageSize()
                    }
                    .disabled(store.isEmpty)
                }
                .padding(.vertical, 2)
            } header: {
                HStack {
                    Text("General")
                }
            }

            Section {
                Defaults.Toggle(key: .clipboardCaptureText) {
                    Text("Text")
                }
                .settingsSearchAnchor(SearchKey.capture)
                Defaults.Toggle(key: .clipboardCaptureLinks) {
                    Text("Links")
                }
                Defaults.Toggle(key: .clipboardCaptureImages) {
                    Text("Images")
                }
                Defaults.Toggle(key: .clipboardCaptureFiles) {
                    Text("Files")
                }
            } header: {
                HStack {
                    Text("Capture")
                }
            } footer: {
                Text("Choose which kinds of copied content are recorded.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .disabled(!historyEnabled)

            Section {
                Defaults.Toggle(key: .clipboardPasteOnClick) {
                    Text("Paste into the active app on click")
                }
                .settingsSearchAnchor(SearchKey.pasteOnClick)
                .disabled(!historyEnabled)
                .onChange(of: pasteOnClick) { _, enabled in
                    guard enabled else { return }
                    Task {
                        isAccessibilityAuthorized = await XPCHelperClient.shared
                            .ensureAccessibilityAuthorization(promptIfNeeded: true)
                    }
                }

                if pasteOnClick && !isAccessibilityAuthorized {
                    HStack {
                        Text("\(AccessibilityPermission.displayName) Required")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Grant Access") {
                            Task {
                                isAccessibilityAuthorized = await XPCHelperClient.shared
                                    .ensureAccessibilityAuthorization(promptIfNeeded: true)
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Paste")
                }
            } footer: {
                Text("Clicking an item copies it. With this on, the notch or the bottom strip also closes and presses ⌘V in the app you were using, which needs \(AccessibilityPermission.displayName). Nothing is pasted while this is off.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section {
                KeyboardShortcuts.Recorder("Open the bottom strip:", name: .openClipboardShelf)
                    .settingsSearchAnchor(SearchKey.bottomStrip)
                    .disabled(!historyEnabled)
            } header: {
                Text("Bottom Strip")
            } footer: {
                Text("Shows the history in a strip along the bottom of the screen. Use ← and → to choose an item, Return to paste it (or copy it, with pasting off), ⌘1 to ⌘9 for the first nine items, and Esc or a click elsewhere to close. The notch's own shortcut is under Shortcuts.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section {
                ForEach(store.categories) { category in
                    ClipboardCategoryRow(category: category, store: store)
                }
                HStack {
                    TextField("New category", text: $newCategoryName)
                        .onSubmit(addCategory)
                    Button("Add", action: addCategory)
                        .disabled(ClipboardCategory.cleanedName(newCategoryName) == nil)
                }
                .settingsSearchAnchor(SearchKey.categories)
            } header: {
                Text("Categories")
            } footer: {
                Text("Put items in categories from their right-click menu, then filter by category in the notch or the bottom strip. Deleting a category keeps its items. Pinned items are listed first and are not removed by the item limit or by Clear in the notch.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .disabled(!historyEnabled)

            Section {
                Defaults.Toggle(key: .clipboardIgnoreConcealed) {
                    Text("Ignore sensitive content")
                }
                .settingsSearchAnchor(SearchKey.ignoreSensitive)
                .disabled(!historyEnabled)
            } header: {
                HStack {
                    Text("Privacy")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Password managers mark copied passwords as concealed. When this is on, those items are never recorded.")
                    Text("Clipboard history is stored unencrypted in Application Support.")
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Clipboard")
        .onAppear { refreshStorageSize() }
        .onChange(of: store.items.count) { refreshStorageSize() }
        .task {
            guard pasteOnClick else { return }
            isAccessibilityAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
        }
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityAuthorizationChanged)) { notification in
            if let granted = notification.userInfo?["granted"] as? Bool {
                isAccessibilityAuthorized = granted
            }
        }
    }

    private func addCategory() {
        guard store.createCategory(named: newCategoryName) != nil else { return }
        newCategoryName = ""
    }

    private func refreshStorageSize() {
        Task {
            // Detached so the directory scan does not run on main; the closure captures nothing
            // from the view.
            blobBytes = await Task.detached(priority: .utility) {
                ClipboardBlobStore.shared.totalBytesOnDisk()
            }.value
        }
    }
}

extension ClipboardSettings {
    enum SearchKey: String, SettingsSearchKey {
        case enableHistory
        case itemsToKeep
        case capture
        case ignoreSensitive
        case pasteOnClick
        case bottomStrip
        case categories

        static let tab = SettingsTab.clipboard

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableHistory: .init("Enable clipboard history", section: "General")
            case .itemsToKeep: .init("Items to keep", section: "General")
            case .capture: .init("Capture text, links, images and files", section: "Capture")
            case .ignoreSensitive: .init("Ignore sensitive content", section: "Privacy")
            case .pasteOnClick: .init("Paste into the active app on click", section: "Paste")
            case .bottomStrip: .init("Open the bottom strip", section: "Bottom Strip")
            case .categories: .init("Categories", section: "Categories")
            }
        }
    }
}

/// One category in Settings: rename in place, or delete (its items stay in the history).
private struct ClipboardCategoryRow: View {
    let category: ClipboardCategory
    @ObservedObject var store: ClipboardStore
    @State private var name = ""

    var body: some View {
        HStack {
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
            TextField("Name", text: $name)
                .labelsHidden()
                .onSubmit { store.renameCategory(category.id, to: name) }
            Text("\(store.items.filter { $0.categoryIDs.contains(category.id) }.count) items")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(role: .destructive) {
                store.deleteCategory(category.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete category")
        }
        .onAppear { name = category.name }
        .onChange(of: category.name) { _, newName in name = newName }
        .onDisappear { store.renameCategory(category.id, to: name) }
    }
}
