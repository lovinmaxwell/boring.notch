//
//  LinkedFolderShelfService.swift
//  boringNotch
//
//  Created by Codex on 2025-10-11.
//

import Foundation

/// Reads and writes the folder the user linked to the shelf.
/// The folder is reached only through the security-scoped bookmark made from the user's choice in an open panel.
enum LinkedFolderShelfService {
    struct Entry: Sendable {
        let url: URL
        let bookmark: Data
    }

    static let maxRecentItemLimit = 50

    /// The `limit` most recently modified items of the folder, newest first.
    static func recentEntries(in folderURL: URL, limit: Int) async -> [Entry] {
        guard limit > 0 else { return [] }

        return folderURL.accessSecurityScopedResource { accessibleURL in
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: accessibleURL,
                includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            let dated = urls.map { (url: $0, date: resourceDate(for: $0)) }
            let sorted = dated.sorted { lhs, rhs in
                if lhs.date == rhs.date {
                    return lhs.url.lastPathComponent.localizedCaseInsensitiveCompare(rhs.url.lastPathComponent) == .orderedAscending
                }
                return lhs.date > rhs.date
            }

            return sorted.prefix(limit).compactMap { entry in
                guard let bookmark = try? Bookmark(url: entry.url) else { return nil }
                return Entry(url: entry.url.standardizedFileURL, bookmark: bookmark.data)
            }
        }
    }

    /// Writes dropped content into the folder and returns the URLs that now hold it.
    /// A file that already lives in the folder is touched instead of copied, so it moves to the front.
    static func save(_ kinds: [ShelfItemKind], to folderURL: URL) async -> [URL] {
        guard !kinds.isEmpty else { return [] }

        return folderURL.accessSecurityScopedResource { accessibleURL in
            kinds.compactMap { kind -> URL? in
                switch kind {
                case .file(let bookmarkData):
                    guard let fileURL = Bookmark(data: bookmarkData).resolvedURL else { return nil }
                    return copyFile(fileURL, to: accessibleURL)
                case .text(let string):
                    let destURL = uniqueDestinationURL(in: accessibleURL, baseName: String(localized: "Text"), ext: "txt")
                    return write(Data(string.utf8), to: destURL)
                case .link(let url):
                    let baseName = url.host?.isEmpty == false ? url.host! : String(localized: "Link")
                    let destURL = uniqueDestinationURL(in: accessibleURL, baseName: baseName, ext: "webloc")
                    return write(weblocData(for: url), to: destURL)
                }
            }
        }
    }

    private static func resourceDate(for url: URL) -> Date {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
        return values?.contentModificationDate ?? values?.creationDate ?? .distantPast
    }

    private static func copyFile(_ fileURL: URL, to folderURL: URL) -> URL? {
        fileURL.accessSecurityScopedResource { accessibleURL in
            do {
                let destURL: URL
                if accessibleURL.deletingLastPathComponent().standardizedFileURL == folderURL.standardizedFileURL {
                    destURL = accessibleURL
                } else {
                    destURL = uniqueDestinationURL(
                        in: folderURL,
                        baseName: accessibleURL.deletingPathExtension().lastPathComponent,
                        ext: accessibleURL.pathExtension
                    )
                    try FileManager.default.copyItem(at: accessibleURL, to: destURL)
                }
                try touch(destURL)
                return destURL
            } catch {
                Log.shelf.error("Failed to copy \(accessibleURL.lastPathComponent) to linked folder: \(error.localizedDescription)")
                return nil
            }
        }
    }

    private static func write(_ data: Data, to destURL: URL) -> URL? {
        do {
            try data.write(to: destURL, options: .withoutOverwriting)
            return destURL
        } catch {
            Log.shelf.error("Failed to save \(destURL.lastPathComponent) to linked folder: \(error.localizedDescription)")
            return nil
        }
    }

    private static func touch(_ url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private static func weblocData(for url: URL) -> Data {
        let plist: [String: String] = ["URL": url.absoluteString]
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data()
    }

    private static func uniqueDestinationURL(in folderURL: URL, baseName: String, ext: String) -> URL {
        func candidate(_ name: String) -> URL {
            let url = folderURL.appendingPathComponent(name)
            return ext.isEmpty ? url : url.appendingPathExtension(ext)
        }

        var url = candidate(baseName)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = candidate("\(baseName) \(counter)")
            counter += 1
        }
        return url
    }
}
