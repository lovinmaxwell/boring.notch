//
//  ShelfSettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import AppKit
import Defaults
import SwiftUI

struct ShelfSettingsView: View {
    @Default(.shelfTapToOpen) var shelfTapToOpen: Bool
    @Default(.quickShareProvider) var quickShareProvider
    @Default(.expandedDragDetection) var expandedDragDetection: Bool
    @Default(.expandedDragDetectionHeight) var expandedDragDetectionHeight: Double
    @Default(.boringShelf) var boringShelf: Bool
    @Default(.floatingDropTarget) var floatingDropTarget: Bool
    @Default(.floatingDropTargetShakeTrigger) var floatingDropTargetShakeTrigger: Bool
    @Default(.floatingDropTargetShakeSensitivity) var floatingDropTargetShakeSensitivity
    @Default(.appleIntelligencePDFSummary) var appleIntelligencePDFSummary: Bool
    @Default(.linkedShelfFolderBookmark) var linkedShelfFolderBookmark
    @Default(.linkedShelfRecentItemLimit) var linkedShelfRecentItemLimit
    @StateObject private var quickShareService = QuickShareService.shared

    private var selectedProvider: QuickShareProvider? {
        quickShareService.availableProviders.first(where: { $0.id == quickShareProvider })
    }

    private var linkedFolderName: String? {
        guard let linkedShelfFolderBookmark else { return nil }
        return Bookmark(data: linkedShelfFolderBookmark).resolvedURL?.lastPathComponent
    }

    /// The sandbox grants the folder through the open panel; the security-scoped bookmark keeps that access across launches.
    private func chooseLinkedFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Linked Folder")
        panel.prompt = String(localized: "Link")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            linkedShelfFolderBookmark = try Bookmark(url: url).data
        } catch {
            Log.shelf.error("Failed to create bookmark for linked folder: \(error.localizedDescription)")
        }
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .boringShelf) {
                    Text("Enable shelf")
                }
                .settingsSearchAnchor(SearchKey.enableShelf)
                Defaults.Toggle(key: .openShelfByDefault) {
                    Text("Open shelf by default if items are present")
                }
                .settingsSearchAnchor(SearchKey.openByDefault)
                Defaults.Toggle(key: .showRecentShelfItemOnHome) {
                    Text("Show most recent shelf item next to the player")
                }
                .settingsSearchAnchor(SearchKey.recentItemOnHome)
                Defaults.Toggle(key: .expandedDragDetection) {
                    Text("Expanded drag detection area")
                }
                .onChange(of: expandedDragDetection) {
                    notifyDragDetectionChanged()
                }
                .settingsSearchAnchor(SearchKey.expandedDragDetection)
                if expandedDragDetection {
                    Slider(value: $expandedDragDetectionHeight, in: 40...Double(openNotchSize.height), step: 10) {
                        Text(
                            "Drag detection height - \(expandedDragDetectionHeight, format: .number.precision(.fractionLength(0)))",
                            comment: "Slider label showing how far below the top of the screen a file drag opens the shelf."
                        )
                    }
                    .onChange(of: expandedDragDetectionHeight) {
                        notifyDragDetectionChanged()
                    }
                }
                Defaults.Toggle(key: .copyOnDrag) {
                    Text("Copy items on drag")
                }
                .settingsSearchAnchor(SearchKey.copyOnDrag)
                Defaults.Toggle(key: .autoRemoveShelfItems) {
                    Text("Remove from shelf after dragging")
                }
                .settingsSearchAnchor(SearchKey.removeAfterDragging)
                Defaults.Toggle(key: .reverseShelfOrdering) {
                    Text("Keep newer shelf items in front")
                }
                .settingsSearchAnchor(SearchKey.newerItemsInFront)
            } header: {
                Text("General")
            }

            Section {
                Defaults.Toggle(key: .shelfConvertTarget) {
                    Text("Show Convert target")
                }
                .settingsSearchAnchor(SearchKey.convertTarget)
            } header: {
                Text("Convert")
            } footer: {
                Text("Drop files on Convert and pick a format: videos to MP4, MOV, GIF or sound only (M4A, WAV, AIFF, MP3), audio between M4A, WAV, AIFF and MP3, images to other image formats or PDF, and documents to TXT or PDF. Converted files appear on the shelf. Everything runs on your Mac.")
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            .disabled(!boringShelf)

            VideoDownloadsSettingsSection()
                .disabled(!boringShelf)

            Section {
                Defaults.Toggle(key: .floatingDropTarget) {
                    Text("Enable floating holders")
                }
                Defaults.Toggle(key: .floatingDropTargetShakeTrigger) {
                    Text("Open by shaking while dragging")
                }
                .disabled(!floatingDropTarget)
                Picker("Shake sensitivity", selection: $floatingDropTargetShakeSensitivity) {
                    ForEach(DropTargetShakeSensitivity.allCases) { sensitivity in
                        Text(sensitivity.localizedString).tag(sensitivity)
                    }
                }
                .disabled(!floatingDropTarget || !floatingDropTargetShakeTrigger)
                Defaults.Toggle(key: .floatingDropTargetShiftTrigger) {
                    Text("Open by holding Shift while dragging")
                }
                .disabled(!floatingDropTarget)
            } header: {
                Text("Floating holders")
            } footer: {
                Text("Opens a holder beside the pointer while dragging files or text. Dropped items stay in the holder until you drag them out, keep them on the shelf, or close it. Each drag can open another holder.")
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            .disabled(!boringShelf)

            Section {
                Defaults.Toggle(key: .appleIntelligencePDFSummary) {
                    Text("Summarize PDFs with Apple Intelligence")
                }
                .disabled(!PDFAppleIntelligenceSummaryService.isSupportedOS)
                .onChange(of: appleIntelligencePDFSummary) { _, enabled in
                    if !enabled { AppleIntelligencePDFSummaryState.shared.dismiss() }
                }
                .settingsSearchAnchor(SearchKey.appleIntelligencePDFSummary)
                if appleIntelligencePDFSummary,
                   PDFAppleIntelligenceSummaryService.isSupportedOS,
                   let reason = PDFAppleIntelligenceSummaryService.unavailabilityReason() {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Apple Intelligence")
            } footer: {
                Group {
                    if PDFAppleIntelligenceSummaryService.isSupportedOS {
                        Text("Adds a shelf tile and a context-menu item that summarize PDFs, with follow-up questions. Text is processed by the on-device model and never leaves your Mac.")
                    } else {
                        Text("Requires macOS 26 or later with Apple Intelligence.")
                    }
                }
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .font(.caption)
            }

            Section {
                LabeledContent("Linked folder") {
                    HStack {
                        Text(linkedFolderName ?? String(localized: "None"))
                            .foregroundStyle(.secondary)
                        Button(linkedShelfFolderBookmark == nil ? LocalizedStringKey("Choose…") : LocalizedStringKey("Change…")) {
                            chooseLinkedFolder()
                        }
                        if linkedShelfFolderBookmark != nil {
                            Button("Unlink") {
                                linkedShelfFolderBookmark = nil
                            }
                        }
                    }
                }
                .settingsSearchAnchor(SearchKey.linkedFolder)
                if linkedShelfFolderBookmark != nil {
                    Stepper(value: $linkedShelfRecentItemLimit, in: 1...LinkedFolderShelfService.maxRecentItemLimit) {
                        Text("Recent items shown: \(linkedShelfRecentItemLimit)")
                    }
                }
            } header: {
                Text("Linked Folder")
            } footer: {
                Text("Shows the most recent items of a folder on the shelf. Items dropped on the shelf are saved into that folder.")
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            .disabled(!boringShelf)

            Section {
                Picker("Quick Share Service", selection: $quickShareProvider) {
                    ForEach(quickShareService.availableProviders, id: \.id) { provider in
                        HStack {
                            Group {
                                if let icon = quickShareService.icon(for: provider.id, size: 16) {
                                    Image(nsImage: icon)
                                        .resizable().scaledToFit()
                                } else {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                            .frame(width: 16, height: 16)
                            .foregroundColor(.accentColor)
                            Text(provider.id)
                        }
                        .tag(provider.id)
                    }
                }
                .pickerStyle(.menu)
                .settingsSearchAnchor(SearchKey.quickShareService)

                if let selectedProvider = selectedProvider {
                    HStack {
                        Group {
                            if let icon = quickShareService.icon(for: selectedProvider.id, size: 16) {
                                Image(nsImage: icon)
                                    .resizable().scaledToFit()
                            } else {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                        .frame(width: 16, height: 16)
                        .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Currently selected: \(selectedProvider.id)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("Files dropped on the shelf will be shared via this service")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                HStack {
                    Text("Quick Share")
                }
            } footer: {
                Text("Choose which service to use when sharing files from the shelf. Click the shelf button to select files, or drag files onto it to share immediately.")
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Shelf")
        .task { await quickShareService.discoverIfMissing(quickShareProvider) }
    }

    private func notifyDragDetectionChanged() {
        NotificationCenter.default.post(
            name: Notification.Name.expandedDragDetectionChanged,
            object: nil
        )
    }
}

extension ShelfSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case enableShelf
        case openByDefault
        case recentItemOnHome
        case expandedDragDetection
        case copyOnDrag
        case removeAfterDragging
        case newerItemsInFront
        case appleIntelligencePDFSummary
        case linkedFolder
        case quickShareService
        case convertTarget
        case videoDownloads

        static let tab = SettingsTab.shelf

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableShelf: .init("Enable shelf", section: "General")
            case .openByDefault: .init("Open shelf by default if items are present", section: "General")
            case .expandedDragDetection: .init("Expanded drag detection area", section: "General")
            case .copyOnDrag: .init("Copy items on drag", section: "General")
            case .removeAfterDragging: .init("Remove from shelf after dragging", section: "General")
            case .recentItemOnHome: .init("Show most recent shelf item next to the player", section: "General")
            case .newerItemsInFront: .init("Keep newer shelf items in front", section: "General")
            case .appleIntelligencePDFSummary: .init(
                "Summarize PDFs with Apple Intelligence",
                section: "Apple Intelligence",
                keywords: ["PDF", "summary", "AI"]
            )
            case .linkedFolder: .init("Linked folder", section: "Linked Folder")
            case .quickShareService: .init("Quick Share Service", section: "Quick Share")
            case .videoDownloads: .init("Download videos from copied links", section: "Video links", keywords: ["video", "YouTube", "yt-dlp", "download"])
            case .convertTarget: .init("Show Convert target", section: "Convert", keywords: ["convert", "MP4", "GIF", "PDF", "WAV"])
            }
        }
    }
}
