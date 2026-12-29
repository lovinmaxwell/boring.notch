//
//  ShelfDropService.swift
//  boringNotch
//
//  Created by Alexander on 2025-09-26.
//

import AppKit
import Foundation
import UniformTypeIdentifiers

struct ShelfDropService {
    static let supportedContentTypes: [UTType] = [.fileURL, .url, .utf8PlainText, .plainText, .data]

    /// The drag monitor only opens the floating target for content it can identify without
    /// loading providers. Generic data remains accepted once a drop reaches the shelf.
    private static let detectablePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        NSPasteboard.PasteboardType(UTType.url.identifier),
        .string
    ]

    static func canAccept(_ pasteboard: NSPasteboard) -> Bool {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return false }
        return items.allSatisfy { item in
            item.types.contains { detectablePasteboardTypes.contains($0) }
        }
    }

    static func items(
        from providers: [NSItemProvider], volatility: VolatileDropPolicy = .standard
    ) async -> [ShelfItem] {
        // Process providers concurrently for better performance with large drops
        await withTaskGroup(of: ShelfItem?.self) { group in
            for provider in providers {
                group.addTask {
                    await processProvider(provider, volatility)
                }
            }

            var results: [ShelfItem] = []
            results.reserveCapacity(providers.count)

            for await item in group {
                if let item = item {
                    results.append(item)
                }
            }

            return results
        }
    }

    private static func processProvider(
        _ provider: NSItemProvider, _ volatility: VolatileDropPolicy
    ) async -> ShelfItem? {
        if let actualFileURL = await provider.extractFileURL() {
            if let item = await fileItem(for: actualFileURL, volatility) { return item }
            // The advertised file cannot be opened (e.g. a mail attachment that is not on disk
            // yet). Ask for the bytes; the generic fallbacks would only save the URL itself.
            return provider.hasPromisedContentType ? await promisedItem(for: provider) : nil
        }

        if let url = await provider.extractURL() {
            if url.isFileURL {
                return await fileItem(for: url, volatility)
            } else {
                return await ShelfItem(kind: .link(url: url), isTemporary: false)
            }
        }

        if let text = await provider.extractText() {
            return await ShelfItem(kind: .text(string: text), isTemporary: false)
        }

        // File promises (e.g. attachments dragged out of Mail, Spark, Outlook, Messages)
        // vend no real file URL, so fulfill the promise and shelf the copied temp file.
        if let item = await promisedItem(for: provider) {
            return item
        }

        if let data = await provider.loadData() {
            if let tempDataURL = await TemporaryFileStorageService.shared.createTempFile(for: .data(data, suggestedName: provider.suggestedName)),
               let bookmark = createBookmark(for: tempDataURL) {
                return await ShelfItem(kind: .file(bookmark: bookmark), isTemporary: true)
            }
            return nil
        }

        if let fileURL = await provider.extractItem() {
            return await fileItem(for: fileURL, volatility)
        }

        return nil
    }

    private static func promisedItem(for provider: NSItemProvider) async -> ShelfItem? {
        guard let promisedURL = await provider.extractPromisedFile(),
              let bookmark = createBookmark(for: promisedURL) else { return nil }
        return await ShelfItem(kind: .file(bookmark: bookmark), isTemporary: true)
    }

    private static func fileItem(for url: URL, _ volatility: VolatileDropPolicy) async -> ShelfItem? {
        // A bookmark only points at the file. One staged by the dragging app (e.g. a mail
        // attachment) can be deleted right after the drop, so the shelf keeps its own copy.
        if volatility.isVolatile(url),
           let copy = TemporaryFileStorageService.shared.copyToTemporaryFile(url),
           let bookmark = createBookmark(for: copy) {
            return await ShelfItem(kind: .file(bookmark: bookmark), isTemporary: true)
        }
        guard let bookmark = createBookmark(for: url) else { return nil }
        let isTemporary = TemporaryFileStorageService.shared.isTemporaryDropURL(url)
        return await ShelfItem(kind: .file(bookmark: bookmark), isTemporary: isTemporary)
    }

    private static func createBookmark(for url: URL) -> Data? {
        return (try? Bookmark(url: url))?.data
    }
}

/// Tells apart files staged somewhere their owner may delete them at any moment (temporary and
/// cache folders) from the user's own files, which the shelf only points at.
struct VolatileDropPolicy: Sendable {
    /// Folders this app cleans up itself; files there need no further copy.
    var ownDirectories: [URL]
    /// The app's temporary folder. Only the entries the app created in it are its own: the
    /// system and frameworks stage files there too, and delete them when they like.
    var temporaryDirectory: URL?

    static var standard: VolatileDropPolicy {
        var own: [URL] = []
        if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            own.append(caches.appendingPathComponent("TemporaryDrop", isDirectory: true))
        }
        return VolatileDropPolicy(
            ownDirectories: own,
            temporaryDirectory: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))
    }

    func isVolatile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = Self.components(url)
        if ownDirectories.contains(where: { path.starts(with: Self.components($0)) }) { return false }
        if let temporaryDirectory {
            let root = Self.components(temporaryDirectory)
            if path.count > root.count, path.starts(with: root),
               TemporaryFileStorageService.isManagedTemporaryEntryName(path[root.count]) {
                return false
            }
        }
        if path.first == "tmp" || path.starts(with: ["var", "folders"]) { return true }
        if path.contains("TemporaryItems") { return true }

        // ~/Library/Caches, and the temporary and cache folders inside other apps' containers.
        // iCloud Drive and other cloud folders also live in ~/Library and must not match.
        guard path.count > 3, path[0] == "Users", path[2] == "Library" else { return false }
        let inLibrary = path.dropFirst(3)
        switch inLibrary.first {
        case "Caches":
            return true
        case "Containers", "Group Containers":
            // Skip the container's own name, and the file's.
            let folders = inLibrary.dropFirst(2).dropLast()
            return folders.contains("tmp") || folders.contains("Caches")
        default:
            return false
        }
    }

    /// Path components without the root, with `/private/tmp` and `/tmp` spelled alike.
    private static func components(_ url: URL) -> [String] {
        var components = Array(url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.dropFirst())
        if components.first == "private" { components.removeFirst() }
        return components
    }
}
