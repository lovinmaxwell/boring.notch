//
//  ClipboardSettingsView.swift
//  boringNotch
//
//  Clipboard history settings from PR 1449, moved out of the old single-file
//  SettingsView into its own settings tab.
//

import Defaults
import SwiftUI

struct ClipboardSettings: View {
    @Default(.clipboardHistoryEnabled) var historyEnabled: Bool
    @Default(.clipboardHistoryLimit) var historyLimit: Int
    @Default(.clipboardPasteOnClick) var pasteOnClick: Bool
    @State private var isAccessibilityAuthorized = true
    @ObservedObject private var store = ClipboardStore.shared

    @State private var blobBytes: Int = 0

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
                Text("Clicking an item copies it. With this on, the notch also closes and presses ⌘V in the app you were using, which needs \(AccessibilityPermission.displayName).")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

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

        static let tab = SettingsTab.clipboard

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableHistory: .init("Enable clipboard history", section: "General")
            case .itemsToKeep: .init("Items to keep", section: "General")
            case .capture: .init("Capture text, links, images and files", section: "Capture")
            case .ignoreSensitive: .init("Ignore sensitive content", section: "Privacy")
            case .pasteOnClick: .init("Paste into the active app on click", section: "Paste")
            }
        }
    }
}
