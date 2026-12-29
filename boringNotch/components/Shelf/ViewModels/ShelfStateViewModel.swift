//
//  ShelfStateViewModel.swift
//  boringNotch
//
//  Created by Alexander on 2025-10-09.

import AppKit
import Combine
import Darwin
import Defaults
import Foundation

@MainActor
final class ShelfStateViewModel: ObservableObject {
    static let shared = ShelfStateViewModel()

    @Published private(set) var items: [ShelfItem] = [] {
        didSet { schedulePersistence() }
    }
    /// The most recent items of the linked folder, oldest first so the newest sits where a new drop lands.
    /// Not persisted: the folder is the source of truth.
    @Published private(set) var linkedItems: [ShelfItem] = []

    @Published var isLoading: Bool = false

    /// Everything the shelf shows: stored items followed by the linked folder's items.
    var displayItems: [ShelfItem] {
        linkedItems.isEmpty ? items : items + linkedItems
    }

    var isEmpty: Bool { items.isEmpty && linkedItems.isEmpty }

    /// The newest item from the linked folder, else the newest stored item.
    var mostRecentHomeItem: ShelfItem? {
        linkedItems.last ?? items.last
    }

    // Debounced persistence
    private var persistenceTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private let persistenceDelay: Duration = .seconds(1)

    // Linked folder
    private var linkedRefreshTask: Task<Void, Never>?
    private var linkedFolderWatcher: DispatchSourceFileSystemObject?
    private var linkedFolderWatcherPath: String?
    private let linkedFolderWatcherQueue = DispatchQueue(label: "linked-shelf-watcher", qos: .utility)
    private var linkedFolderSettingsCancellables: Set<AnyCancellable> = []

    private init() {
        let loadResult = ShelfPersistenceService.shared.load()
        items = loadResult.items
        observeLinkedFolderSettings()

        guard loadResult.isComplete else { return }

        var referencedURLs: [URL] = []
        for item in items {
            guard case .file(let bookmarkData) = item.kind else { continue }
            guard let url = Bookmark(data: bookmarkData).resolvedURL else { return }
            referencedURLs.append(url)
        }
        // Deleting a large backlog can take seconds; keep it off the main thread.
        let cutoff = Date()
        Task.detached(priority: .utility) {
            TemporaryFileStorageService.shared.cleanupOrphanedTemporaryFiles(
                referencedURLs: referencedURLs,
                createdBefore: cutoff
            )
        }
    }

    private func schedulePersistence() {
        persistenceTask?.cancel()
        persistenceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.persistenceDelay ?? .seconds(1))
            guard let self = self, !Task.isCancelled else { return }
            await ShelfPersistenceService.shared.saveAsync(self.items)
        }
    }

    func add(_ newItems: [ShelfItem]) {
        guard !newItems.isEmpty else { return }
        var merged = items
        // Deduplicate by identityKey while preserving order (existing first)
        var seen: Set<String> = Set(merged.map { $0.identityKey })
        for it in newItems {
            let key = it.identityKey
            if !seen.contains(key) {
                merged.append(it)
                seen.insert(key)
            }
        }
        items = merged
    }

    /// - Parameter keepingStoredData: leave the item's temporary file on disk for now. Used after
    ///   a drag, where the receiving app may read the file long after the drag ends; the orphan
    ///   cleanup at the next launch deletes it.
    func remove(_ item: ShelfItem, keepingStoredData: Bool = false) {
        // Linked folder items are the user's files; they leave the shelf only by leaving the folder.
        guard isStoredItem(item) else { return }
        if let url = item.fileURL {
            Task { await ThumbnailService.shared.clearCache(for: url) }
        }
        if !keepingStoredData {
            item.cleanupStoredData()
        }
        items.removeAll { $0.id == item.id }
    }

    func removeAll() {
        guard !items.isEmpty else { return }
        cleanupTask?.cancel()
        cleanupTask = nil

        let itemsToRemove = items
        for item in itemsToRemove {
            item.cleanupStoredData()
        }
        items.removeAll()
        ShelfSelectionModel.shared.clear()
        Task {
            await ThumbnailService.shared.clearCache()
        }
    }

    func isStoredItem(_ item: ShelfItem) -> Bool {
        items.contains(where: { $0.id == item.id })
    }

    func updateBookmark(for item: ShelfItem, bookmark: Data) {
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            if case .file = items[idx].kind {
                items[idx] = ShelfItem(id: items[idx].id, kind: .file(bookmark: bookmark), isTemporary: items[idx].isTemporary)
            }
        } else if let idx = linkedItems.firstIndex(where: { $0.id == item.id }) {
            if case .file = linkedItems[idx].kind {
                linkedItems[idx] = ShelfItem(id: linkedItems[idx].id, kind: .file(bookmark: bookmark))
            }
        }
    }

    /// `completion` receives the shelf items this drop resolved to, including a file that was already shelved.
    /// With a linked folder, dropped content is written into the folder and the completion gets those folder items.
    func load(
        _ providers: [NSItemProvider],
        completion: (@MainActor ([ShelfItem]) -> Void)? = nil
    ) {
        guard !providers.isEmpty else {
            completion?([])
            return
        }
        isLoading = true
        Task { [weak self] in
            let dropped = await ShelfDropService.items(from: providers)
            guard let self else { return }

            if let folderURL = self.linkedFolderURL() {
                let savedURLs = await LinkedFolderShelfService.save(dropped.map(\.kind), to: folderURL)
                // The folder now holds its own copy; drop the temporary files the drop produced,
                // unless a stored shelf item still points at the same file.
                let storedKeys = Set(self.items.map(\.identityKey))
                dropped.filter { !storedKeys.contains($0.identityKey) }.forEach { $0.cleanupStoredData() }
                await self.reloadLinkedItems()
                self.isLoading = false
                let savedPaths = Set(savedURLs.map { $0.standardizedFileURL.path })
                let matched = self.linkedItems.filter { item in
                    guard let path = item.fileURL?.standardizedFileURL.path else { return false }
                    return savedPaths.contains(path)
                }
                completion?(matched)
                return
            }

            self.add(dropped)
            self.isLoading = false
            let keys = Set(dropped.map(\.identityKey))
            let matched = self.items.filter { keys.contains($0.identityKey) }
            completion?(matched)
        }
    }

    func cleanupInvalidItems() {
        cleanupTask?.cancel()
        let snapshot = items
        cleanupTask = Task { [weak self] in
            var invalid: [ShelfItem] = []
            for item in snapshot {
                guard !Task.isCancelled else { return }
                if case .file(let data) = item.kind, !(await Bookmark(data: data).validate()) {
                    invalid.append(item)
                }
            }
            guard !Task.isCancelled, let self, !invalid.isEmpty else { return }
            // Validation suspends; only remove the same unchanged invalid items (PR 1724).
            // Preserve files added, removed, or refreshed while validation ran.
            let stale = self.items.filter { current in
                invalid.contains { $0.id == current.id && $0.kind == current.kind }
            }
            guard !stale.isEmpty else { return }
            stale.forEach { $0.cleanupStoredData() }
            let staleIDs = Set(stale.map(\.id))
            self.items.removeAll { staleIDs.contains($0.id) }
        }
    }

    /// Resolves the file URL for an item and updates the bookmark if stale.
    /// Use this for user-initiated actions where bookmark refresh is desired.
    func resolveAndUpdateBookmark(for item: ShelfItem) -> URL? {
        guard case .file(let bookmarkData) = item.kind else { return nil }
        let bookmark = Bookmark(data: bookmarkData)
        let result = bookmark.resolve()
        if let refreshed = result.refreshedData, refreshed != bookmarkData {
            NSLog("Bookmark for \(item) stale; refreshing")
            updateBookmark(for: item, bookmark: refreshed)
        }
        return result.url
    }

    func resolveFileURLs(for items: [ShelfItem]) -> [URL] {
        items.compactMap { $0.fileURL }
    }

    @MainActor
    func flushSync() {
        // Cancel any scheduled persistence task (we'll save synchronously now)
        persistenceTask?.cancel()
        persistenceTask = nil

        // Perform a synchronous, atomic save to disk
        ShelfPersistenceService.shared.save(self.items)
    }

    // MARK: - Linked folder

    /// Re-reads the linked folder. Called when the settings change, the folder changes, or the shelf appears.
    func refreshLinkedItems() {
        linkedRefreshTask?.cancel()
        linkedRefreshTask = Task { [weak self] in
            await self?.reloadLinkedItems()
        }
    }

    private func observeLinkedFolderSettings() {
        Defaults.publisher(.linkedShelfFolderBookmark, options: [])
            .sink { [weak self] _ in Task { @MainActor in self?.refreshLinkedItems() } }
            .store(in: &linkedFolderSettingsCancellables)
        Defaults.publisher(.linkedShelfRecentItemLimit, options: [])
            .sink { [weak self] _ in Task { @MainActor in self?.refreshLinkedItems() } }
            .store(in: &linkedFolderSettingsCancellables)
        refreshLinkedItems()
    }

    /// Resolves the linked folder bookmark, storing a refreshed bookmark when the folder moved.
    private func linkedFolderURL() -> URL? {
        guard let bookmarkData = Defaults[.linkedShelfFolderBookmark] else { return nil }
        let result = Bookmark(data: bookmarkData).resolve()
        if let refreshed = result.refreshedData, refreshed != bookmarkData {
            Defaults[.linkedShelfFolderBookmark] = refreshed
        }
        return result.url
    }

    private func reloadLinkedItems() async {
        guard let folderURL = linkedFolderURL() else {
            stopLinkedFolderWatcher()
            clearLinkedItems()
            return
        }
        startLinkedFolderWatcher(for: folderURL)

        let limit = min(max(Defaults[.linkedShelfRecentItemLimit], 0), LinkedFolderShelfService.maxRecentItemLimit)
        let entries = await LinkedFolderShelfService.recentEntries(in: folderURL, limit: limit)
        guard !Task.isCancelled else { return }

        // Keep each file's identity across reloads so selection and thumbnails survive a refresh.
        var existingIDs: [String: UUID] = [:]
        for item in linkedItems {
            if let path = item.fileURL?.standardizedFileURL.path {
                existingIDs[path] = item.id
            }
        }
        linkedItems = entries.reversed().map { entry in
            ShelfItem(id: existingIDs[entry.url.path] ?? UUID(), kind: .file(bookmark: entry.bookmark))
        }
    }

    private func clearLinkedItems() {
        guard !linkedItems.isEmpty else { return }
        let linkedIDs = Set(linkedItems.map(\.id))
        linkedItems = []
        let selection = ShelfSelectionModel.shared
        if !selection.selectedIDs.isDisjoint(with: linkedIDs) {
            selection.clear()
        }
    }

    private func startLinkedFolderWatcher(for folderURL: URL) {
        let path = folderURL.standardizedFileURL.path
        guard linkedFolderWatcherPath != path else { return }
        stopLinkedFolderWatcher()

        // The watcher holds the folder's security scope until it is cancelled.
        let didStartAccess = folderURL.startAccessingSecurityScopedResource()
        let fd = open(folderURL.path, O_EVTONLY)
        guard fd >= 0 else {
            if didStartAccess { folderURL.stopAccessingSecurityScopedResource() }
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename, .delete],
            queue: linkedFolderWatcherQueue
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.scheduleLinkedItemsRefresh() }
        }
        source.setCancelHandler {
            close(fd)
            if didStartAccess { folderURL.stopAccessingSecurityScopedResource() }
        }
        linkedFolderWatcherPath = path
        linkedFolderWatcher = source
        source.resume()
    }

    private func stopLinkedFolderWatcher() {
        linkedFolderWatcher?.cancel()
        linkedFolderWatcher = nil
        linkedFolderWatcherPath = nil
    }

    /// Folder events arrive in bursts while a file is written; reload once they settle.
    private func scheduleLinkedItemsRefresh() {
        linkedRefreshTask?.cancel()
        linkedRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await self?.reloadLinkedItems()
        }
    }
}
