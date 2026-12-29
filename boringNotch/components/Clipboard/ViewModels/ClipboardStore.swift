//
//  ClipboardStore.swift
//  boringNotch
//

import AppKit
import Combine
import Defaults
import Foundation

/// Owns the clipboard history array and everything that mutates it.
///
/// Newest-first, unlike `ShelfStateViewModel` which appends. Duplicates move to the front and
/// have their timestamp refreshed rather than being skipped: re-copying something from an hour
/// ago should surface it.
@MainActor
final class ClipboardStore: ObservableObject {
    static let shared = ClipboardStore()

    @Published private(set) var items: [ClipboardItem] = [] {
        didSet {
            guard persists else { return }
            ClipboardPersistenceService.shared.scheduleSave(items)
        }
    }

    /// User-defined categories, in the order they were created.
    @Published private(set) var categories: [ClipboardCategory] = [] {
        didSet {
            guard persists else { return }
            ClipboardPersistenceService.shared.saveCategories(categories)
        }
    }

    var isEmpty: Bool { items.isEmpty }

    /// False for stores built in tests and previews: they must never touch the real history.
    private let persists: Bool
    private var limitCancellable: AnyCancellable?

    private init() {
        persists = true
        // This does schedule one redundant save of what was just loaded; it is debounced and
        // off-main, and matching `ShelfStateViewModel`'s shape is worth more than avoiding it.
        let categories = ClipboardPersistenceService.shared.loadCategories()
        self.categories = categories
        items = Self.droppingUnknownCategories(
            ClipboardPersistenceService.shared.load(), known: Set(categories.map(\.id)))
        observeLimit()
    }

    /// An in-memory store that never reads or writes the history files.
    init(items: [ClipboardItem], categories: [ClipboardCategory] = []) {
        persists = false
        self.categories = categories
        self.items = items
        observeLimit()
    }

    private func observeLimit() {
        // Lowering the limit in Settings should take effect at once, not on the next copy.
        limitCancellable = Defaults.publisher(.clipboardHistoryLimit)
            .sink { [weak self] _ in
                Task { @MainActor in self?.trimToLimit() }
            }
    }

    /// A crash between deleting a category and saving the history can leave stale ids behind.
    private static func droppingUnknownCategories(_ items: [ClipboardItem], known: Set<UUID>) -> [ClipboardItem] {
        items.map { item in
            guard item.categoryIDs.contains(where: { !known.contains($0) }) else { return item }
            var cleaned = item
            cleaned.categoryIDs.removeAll { !known.contains($0) }
            return cleaned
        }
    }

    // MARK: - Mutation

    func insert(_ item: ClipboardItem) {
        if let existing = items.firstIndex(where: { $0.identityKey == item.identityKey }) {
            // Already known: refresh and move to front. Do not keep the incoming blob — the
            // stored one is identical, and writing it would leak a file per re-copy. The stored
            // entry keeps its pin and categories.
            if case .image(let incoming) = item.kind,
               case .image(let stored) = items[existing].kind,
               incoming.fileName != stored.fileName {
                ClipboardBlobStore.shared.delete(incoming)
            }
            var moved = items.remove(at: existing)
            moved.createdAt = item.createdAt
            moved.sourceBundleID = item.sourceBundleID
            items.insert(moved, at: 0)
            return
        }

        items.insert(item, at: 0)
        trimToLimit()
    }

    func remove(_ item: ClipboardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let removed = items.remove(at: index)
        deleteBlobs(for: [removed])
    }

    /// Removes every item, or every unpinned item when `keepingPinned` is set.
    func clearAll(keepingPinned: Bool = false) {
        let kept = keepingPinned ? items.filter(\.isPinned) : []
        let removed = keepingPinned ? items.filter { !$0.isPinned } : items
        guard !removed.isEmpty else { return }
        items = kept
        deleteBlobs(for: removed)
        guard persists else { return }
        let referenced = kept.referencedBlobFileNames
        Task.detached(priority: .background) {
            ClipboardBlobStore.shared.garbageCollect(keeping: referenced)
        }
    }

    func setPinned(_ pinned: Bool, for item: ClipboardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }),
              items[index].isPinned != pinned else { return }
        items[index].isPinned = pinned
        // Unpinning can push the unpinned count over the limit.
        if !pinned { trimToLimit() }
    }

    /// The limit applies to unpinned items only; the oldest unpinned ones go first.
    private func trimToLimit() {
        let limit = max(1, Defaults[.clipboardHistoryLimit])
        var unpinnedSeen = 0
        var kept: [ClipboardItem] = []
        var evicted: [ClipboardItem] = []
        for item in items {
            if item.isPinned {
                kept.append(item)
            } else if unpinnedSeen < limit {
                unpinnedSeen += 1
                kept.append(item)
            } else {
                evicted.append(item)
            }
        }
        guard !evicted.isEmpty else { return }
        items = kept
        deleteBlobs(for: evicted)
    }

    private func deleteBlobs(for evicted: [ClipboardItem]) {
        guard !evicted.isEmpty, persists else { return }
        Task.detached(priority: .utility) {
            for item in evicted {
                ClipboardBlobStore.shared.deleteBlobs(of: item)
            }
        }
    }

    // MARK: - Categories

    /// Adds a category; returns nil when the name is empty. A name already in use returns the
    /// existing category instead of a duplicate.
    @discardableResult
    func createCategory(named raw: String) -> ClipboardCategory? {
        guard let name = ClipboardCategory.cleanedName(raw) else { return nil }
        if let existing = categories.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        let category = ClipboardCategory(name: name)
        categories.append(category)
        return category
    }

    func renameCategory(_ id: UUID, to raw: String) {
        guard let name = ClipboardCategory.cleanedName(raw),
              let index = categories.firstIndex(where: { $0.id == id }),
              categories[index].name != name else { return }
        categories[index].name = name
    }

    /// Deletes the category and takes it off every item; the items themselves stay.
    func deleteCategory(_ id: UUID) {
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return }
        categories.remove(at: index)
        if items.contains(where: { $0.categoryIDs.contains(id) }) {
            items = items.map { item in
                var item = item
                item.categoryIDs.removeAll { $0 == id }
                return item
            }
        }
    }

    func setCategory(_ categoryID: UUID, assigned: Bool, for item: ClipboardItem) {
        guard categories.contains(where: { $0.id == categoryID }),
              let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let has = items[index].categoryIDs.contains(categoryID)
        if assigned && !has {
            items[index].categoryIDs.append(categoryID)
        } else if !assigned && has {
            items[index].categoryIDs.removeAll { $0 == categoryID }
        }
    }

    func category(withID id: UUID) -> ClipboardCategory? {
        categories.first { $0.id == id }
    }

    // MARK: - Launch housekeeping

    /// Reclaims blob files the history no longer references. Cheap, and the only recovery path
    /// for a crash between trimming and deletion.
    func collectGarbage() {
        let referenced = items.referencedBlobFileNames
        Task.detached(priority: .background) {
            ClipboardBlobStore.shared.garbageCollect(keeping: referenced)
        }
    }
}

// MARK: - Thumbnails

/// Memory cache for card artwork, mirroring `ThumbnailService`'s coalescing so a fast scroll
/// cannot kick off duplicate loads for the same item.
actor ClipboardThumbnailCache {
    static let shared = ClipboardThumbnailCache()

    private var cache: [UUID: NSImage] = [:]
    private var pending: [UUID: Task<NSImage?, Never>] = [:]

    private init() {}

    func thumbnail(for item: ClipboardItem) async -> NSImage? {
        if let cached = cache[item.id] { return cached }
        if let inflight = pending[item.id] { return await inflight.value }

        let task = Task<NSImage?, Never> { [kind = item.kind] in
            await Self.render(kind)
        }
        pending[item.id] = task

        let image = await task.value
        pending[item.id] = nil
        if let image { cache[item.id] = image }
        return image
    }

    func evict(_ id: UUID) {
        cache[id] = nil
        pending[id]?.cancel()
        pending[id] = nil
    }

    func clear() {
        cache.removeAll()
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
    }

    private static func render(_ kind: ClipboardItemKind) async -> NSImage? {
        switch kind {
        case .image(let ref):
            // Prefer the thumbnail blob; fall back to the full image if it was never written.
            let name = ref.thumbFileName ?? ref.fileName
            let url = ClipboardBlobStore.shared.url(forFileName: name)
            guard let data = try? Data(contentsOf: url) else { return nil }
            return NSImage(data: data)

        case .files(let refs):
            guard let first = refs.first else { return nil }
            // A resolvable bookmark buys a real QuickLook preview; otherwise the workspace icon,
            // which is UTI-driven and needs no read access.
            if let bookmarkData = first.bookmark {
                let bookmark = Bookmark(data: bookmarkData)
                if let url = bookmark.resolvedURL,
                   let preview = await ThumbnailService.shared.thumbnail(
                        for: url, size: CGSize(width: 56, height: 56)) {
                    return NSImage(cgImage: preview, size: CGSize(width: 56, height: 56))
                }
            }
            return NSWorkspace.shared.icon(forFile: first.path)

        case .text, .link:
            return nil
        }
    }
}
