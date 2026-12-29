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

    static func items(from providers: [NSItemProvider]) async -> [ShelfItem] {
        // Process providers concurrently for better performance with large drops
        await withTaskGroup(of: ShelfItem?.self) { group in
            for provider in providers {
                group.addTask {
                    await processProvider(provider)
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

    private static func processProvider(_ provider: NSItemProvider) async -> ShelfItem? {
        if let actualFileURL = await provider.extractFileURL() {
            if let item = await fileItem(for: actualFileURL) { return item }
            // The advertised file cannot be opened (e.g. a mail attachment that is not on disk
            // yet). Ask for the bytes; the generic fallbacks would only save the URL itself.
            return provider.hasPromisedContentType ? await promisedItem(for: provider) : nil
        }

        if let url = await provider.extractURL() {
            if url.isFileURL {
                return await fileItem(for: url)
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
            return await fileItem(for: fileURL)
        }

        return nil
    }

    private static func promisedItem(for provider: NSItemProvider) async -> ShelfItem? {
        guard let promisedURL = await provider.extractPromisedFile(),
              let bookmark = createBookmark(for: promisedURL) else { return nil }
        return await ShelfItem(kind: .file(bookmark: bookmark), isTemporary: true)
    }

    private static func fileItem(for url: URL) async -> ShelfItem? {
        guard let bookmark = createBookmark(for: url) else { return nil }
        let isTemporary = TemporaryFileStorageService.shared.isTemporaryDropURL(url)
        return await ShelfItem(kind: .file(bookmark: bookmark), isTemporary: isTemporary)
    }

    private static func createBookmark(for url: URL) -> Data? {
        return (try? Bookmark(url: url))?.data
    }
}
