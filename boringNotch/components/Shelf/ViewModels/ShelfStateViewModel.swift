//
//  ShelfStateViewModel.swift
//  boringNotch
//
//  Created by Alexander on 2025-10-09.

import Foundation
import AppKit

@MainActor
final class ShelfStateViewModel: ObservableObject {
    static let shared = ShelfStateViewModel()

    @Published private(set) var items: [ShelfItem] = [] {
        didSet { schedulePersistence() }
    }

    @Published var isLoading: Bool = false

    var isEmpty: Bool { items.isEmpty }

    // Debounced persistence
    private var persistenceTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private let persistenceDelay: Duration = .seconds(1)

    private init() {
        let loadResult = ShelfPersistenceService.shared.load()
        items = loadResult.items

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

    func remove(_ item: ShelfItem) {
        if let url = item.fileURL {
            Task { await ThumbnailService.shared.clearCache(for: url) }
        }
        item.cleanupStoredData()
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

    func updateBookmark(for item: ShelfItem, bookmark: Data) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        if case .file = items[idx].kind {
            items[idx] = ShelfItem(id: items[idx].id, kind: .file(bookmark: bookmark), isTemporary: items[idx].isTemporary)
        }
    }

    /// `completion` receives the shelf items this drop resolved to, including a file that was already shelved.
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
            await MainActor.run {
                guard let self else { return }
                self.add(dropped)
                self.isLoading = false
                let keys = Set(dropped.map(\.identityKey))
                let matched = self.items.filter { keys.contains($0.identityKey) }
                completion?(matched)
            }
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
}
