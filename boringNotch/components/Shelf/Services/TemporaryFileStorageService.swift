//
//  TemporaryFileStorageService.swift
//  boringNotch
//
//  Created by Alexander on 2025-09-24.
//

import Foundation
import AppKit
import UniformTypeIdentifiers

enum TempFileType {
    case data(Data, suggestedName: String?)
    case text(String)
    case url(URL)
}

final class TemporaryFileStorageService: Sendable {
    static let shared = TemporaryFileStorageService()

    // MARK: - Public Interface

    /// Creates a temporary file and tracks it for manual cleanup
    func createTempFile(for type: TempFileType, deduplicationKey: String? = nil) async -> URL? {
        return await withCheckedContinuation { continuation in
            let result = createTempFile(for: type, deduplicationKey: deduplicationKey)
            continuation.resume(returning: result)
        }
    }

    /// Copies a file another app owns into a new temporary folder, keeping its name.
    func copyToTemporaryFile(_ url: URL) -> URL? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            Log.shelf.error("Failed to copy a dropped file: \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }

    func removeTemporaryFileIfNeeded(at url: URL) {
        guard let rootDirectory = managedTemporaryRoot(for: url) else {
            Log.shelf.debug("Attempted to remove temporary file outside temp directory: \(url.path)")
            return
        }

        do {
            try FileManager.default.removeItem(at: url)
            Log.shelf.debug("Deleted file: \(url.path)")

            var folderURL = url.deletingLastPathComponent()
            while folderURL.standardizedFileURL != rootDirectory.standardizedFileURL {
                let contents = try FileManager.default.contentsOfDirectory(atPath: folderURL.path)
                guard contents.isEmpty else {
                    Log.shelf.debug("Folder not deleted — it still contains \(contents.count) item(s).")
                    break
                }
                try FileManager.default.removeItem(at: folderURL)
                Log.shelf.debug("Folder was empty, deleted folder: \(folderURL.path)")
                folderURL.deleteLastPathComponent()
            }
        } catch {
            Log.shelf.error("Error: \(error.localizedDescription)")
        }
    }

    func isTemporaryDropURL(_ url: URL) -> Bool {
        guard let rootDirectory = temporaryDropDirectoryURL else { return false }
        return isDescendant(url, of: rootDirectory)
    }

    /// Deletes shelf temporary files that no shelf item references: the system's copies in
    /// Caches/TemporaryDrop, and the folders this service and file-promise drops create in the
    /// temporary directory. They are left behind by crashes, force quits and older builds that
    /// never removed them. Entries created at or after `cutoff` are kept, so a drop that lands
    /// while this runs is not mistaken for an orphan.
    func cleanupOrphanedTemporaryFiles(referencedURLs: [URL], createdBefore cutoff: Date) {
        if let temporaryDropDirectoryURL {
            pruneOrphanedEntries(
                under: temporaryDropDirectoryURL,
                referencedURLs: referencedURLs,
                createdBefore: cutoff
            ) { _ in true }
        }
        pruneOrphanedEntries(
            under: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
            referencedURLs: referencedURLs,
            createdBefore: cutoff,
            isManaged: Self.isManagedTemporaryEntryName
        )
    }

    /// Top-level names this app creates in the temporary directory: `<UUID>` (drops, file
    /// promises, image processing), `zip_<UUID>` (Compress) and `paste-<SHA-256>` (paste).
    /// Anything else there belongs to the system or a framework and is left alone.
    static func isManagedTemporaryEntryName(_ name: String) -> Bool {
        if UUID(uuidString: name) != nil { return true }
        if name.hasPrefix("zip_") { return UUID(uuidString: String(name.dropFirst(4))) != nil }
        if name.hasPrefix("paste-") {
            let digest = name.dropFirst(6)
            return digest.count == 64 && digest.allSatisfy(\.isHexDigit)
        }
        return false
    }

    /// Reduces a name supplied by another app to a single path component.
    nonisolated static func safeFilename(_ name: String?, fallback: String) -> String {
        let component = ((name ?? "") as NSString).lastPathComponent
        return ["", ".", "..", "/"].contains(component) ? fallback : component
    }

    // MARK: - Private Implementation

    private func createTempFile(for type: TempFileType, deduplicationKey: String?) -> URL? {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
        let directoryName = deduplicationKey ?? UUID().uuidString

        switch type {
        case .data(let data, let suggestedName):
            let filename = Self.safeFilename(suggestedName, fallback: ".dat")
            let dirURL = tempDir.appendingPathComponent(directoryName, isDirectory: true)
            let fileURL = dirURL.appendingPathComponent(filename)

            do {
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try data.write(to: fileURL)
                return fileURL
            } catch {
                Log.shelf.error("Error: \(error)")
                return nil
            }

        case .text(let string):
            let filename = "\(directoryName).txt"
            let dirURL = tempDir.appendingPathComponent(directoryName, isDirectory: true)
            let fileURL = dirURL.appendingPathComponent(filename)

            guard let data = string.data(using: .utf8) else {
                Log.shelf.error("❌ Failed to convert text to data")
                return nil
            }

            do {
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try data.write(to: fileURL)
                return fileURL
            } catch {
                Log.shelf.error("Error: \(error)")
                return nil
            }

        case .url(let url):
            let filename = "\(url.host ?? directoryName).webloc"
            let dirURL = tempDir.appendingPathComponent(directoryName, isDirectory: true)
            let fileURL = dirURL.appendingPathComponent(filename)

            let weblocContent = createWeblocContent(for: url)
            guard let data = weblocContent.data(using: String.Encoding.utf8) else {
                Log.shelf.error("❌ Failed to create webloc data")
                return nil
            }

            do {
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try data.write(to: fileURL)
                return fileURL
            } catch {
                Log.shelf.error("Error: \(error)")
                return nil
            }
        }
    }

    private var temporaryDropDirectoryURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("TemporaryDrop", isDirectory: true)
    }

    private func managedTemporaryRoot(for url: URL) -> URL? {
        let tempDirectory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        if isDescendant(url, of: tempDirectory) {
            return tempDirectory
        }
        if let temporaryDropDirectoryURL, isDescendant(url, of: temporaryDropDirectoryURL) {
            return temporaryDropDirectoryURL
        }
        return nil
    }

    private func isDescendant(_ url: URL, of rootDirectory: URL) -> Bool {
        let pathComponents = url.standardizedFileURL.pathComponents
        let rootComponents = rootDirectory.standardizedFileURL.pathComponents
        return pathComponents.count > rootComponents.count
            && pathComponents.starts(with: rootComponents)
    }

    func pruneOrphanedEntries(
        under rootDirectory: URL,
        referencedURLs: [URL],
        createdBefore cutoff: Date,
        isManaged: (String) -> Bool
    ) {
        // Bookmarks resolve to real paths while NSTemporaryDirectory() may sit behind a symlink
        // (/var -> /private/var outside the sandbox), so compare resolved paths.
        let root = rootDirectory.resolvingSymlinksInPath()
        let rootComponents = root.pathComponents
        let referencedNames = Set(referencedURLs.compactMap { url -> String? in
            let components = url.resolvingSymlinksInPath().pathComponents
            guard components.count > rootComponents.count,
                  components.starts(with: rootComponents) else { return nil }
            return components[rootComponents.count]
        })

        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.creationDateKey]
            )
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            Log.shelf.error("Failed to list temporary files in \(root.path): \(error.localizedDescription)")
            return
        }

        for entry in entries {
            let name = entry.lastPathComponent
            guard isManaged(name), !referencedNames.contains(name) else { continue }
            guard let created = try? entry.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created < cutoff else { continue }
            do {
                try FileManager.default.removeItem(at: entry)
            } catch {
                Log.shelf.error("Failed to remove orphaned temporary file at \(entry.path): \(error.localizedDescription)")
            }
        }
    }

    private func createFile(at url: URL, data: Data) -> URL? {
        do {
            try data.write(to: url)
            return url
        } catch {
            Log.shelf.error("❌ Failed to create temp file at \(url.path): \(error)")
            return nil
        }
    }
    func createZip(from urls: [URL], suggestedName: String? = nil) async -> URL? {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
        let uuid = UUID().uuidString
        let workingDir = tempDir.appendingPathComponent("zip_\(uuid)", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: workingDir, withIntermediateDirectories: true)
        } catch {
            Log.shelf.error("❌ Failed to create zip working directory: \(error)")
            return nil
        }
        // A failed zip would otherwise strand the working directory, including full copies of
        // every multi-item source.
        var succeeded = false
        defer {
            if !succeeded {
                try? FileManager.default.removeItem(at: workingDir)
            }
        }

        // Helper to run zip process
        func runZip(arguments: [String], currentDirectory: URL) -> Bool {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            proc.arguments = arguments
            proc.currentDirectoryURL = currentDirectory
            do {
                try proc.run()
                proc.waitUntilExit()
                return proc.terminationStatus == 0
            } catch {
                Log.shelf.error("❌ Failed to run zip: \(error)")
                return false
            }
        }

        // Single-item optimization: do not copy contents into the working dir.
        if urls.count == 1, let src = urls.first {
            let isDir = (try? src.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let baseName = src.lastPathComponent
            let archiveName: String
            if isDir {
                // Folder: name as FolderName.zip and include the folder itself in the archive
                archiveName = "\(baseName).zip"
                let archiveURL = workingDir.appendingPathComponent(archiveName)
                // Run zip from the parent directory so the folder is stored as top-level entry
                let parent = src.deletingLastPathComponent()
                let args = ["-r", "-q", archiveURL.path, baseName]
                succeeded = runZip(arguments: args, currentDirectory: parent)
                return succeeded ? archiveURL : nil
            } else {
                // File: include the file only (no parent folders). Name should include original extension.
                archiveName = "\(baseName).zip"
                let archiveURL = workingDir.appendingPathComponent(archiveName)
                let parent = src.deletingLastPathComponent()
                // -j to junk paths and store only the file
                let args = ["-j", "-q", archiveURL.path, baseName]
                succeeded = runZip(arguments: args, currentDirectory: parent)
                return succeeded ? archiveURL : nil
            }
        }

        // Multi-item: copy items into working dir (so their relative structure is preserved), zip, then remove copies.
        for src in urls {
            let dest = workingDir.appendingPathComponent(src.lastPathComponent)
            do {
                if FileManager.default.fileExists(atPath: dest.path) {
                    // Avoid collision by appending a suffix
                    let unique = "\(UUID().uuidString)_\(src.lastPathComponent)"
                    try FileManager.default.copyItem(at: src, to: workingDir.appendingPathComponent(unique))
                } else {
                    try FileManager.default.copyItem(at: src, to: dest)
                }
            } catch {
                Log.shelf.error("⚠️ Failed to copy \(src.path) to working dir: \(error)")
            }
        }

        let archiveName = suggestedName ?? "Archive.zip"
        let archiveURL = workingDir.appendingPathComponent(archiveName)
        let args = ["-r", "-q", archiveURL.path, "."]
        succeeded = runZip(arguments: args, currentDirectory: workingDir)
        if succeeded {
            // Remove the copied (uncompressed) items so the temp folder contains only the archive
            do {
                let contents = try FileManager.default.contentsOfDirectory(at: workingDir, includingPropertiesForKeys: nil)
                for file in contents {
                    if file.standardizedFileURL != archiveURL.standardizedFileURL {
                        try FileManager.default.removeItem(at: file)
                    }
                }
            } catch {
                Log.shelf.error("⚠️ Failed to cleanup working directory after zip: \(error)")
            }
            return archiveURL
        } else {
            return nil
        }
    }

    // MARK: - Content Creation Helpers

    private func createWeblocContent(for url: URL) -> String {
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>URL</key>
            <string>\(url.absoluteString)</string>
        </dict>
        </plist>
        """
    }
}
