//
//  TemporaryFileStorageServiceTests.swift
//  boringNotchTests
//

import XCTest
@testable import boringNotch

final class TemporaryFileStorageServiceTests: XCTestCase {
    /// Startup cleanup deletes matching entries in the temporary directory, so anything that is
    /// not a shelf-created folder must never match.
    func testOnlyShelfCreatedTemporaryEntriesAreManaged() {
        let uuid = UUID().uuidString
        let digest = String(repeating: "a1", count: 32)

        XCTAssertTrue(TemporaryFileStorageService.isManagedTemporaryEntryName(uuid))
        XCTAssertTrue(TemporaryFileStorageService.isManagedTemporaryEntryName("zip_\(uuid)"))
        XCTAssertTrue(TemporaryFileStorageService.isManagedTemporaryEntryName("paste-\(digest)"))

        XCTAssertFalse(TemporaryFileStorageService.isManagedTemporaryEntryName("TemporaryItems"))
        XCTAssertFalse(TemporaryFileStorageService.isManagedTemporaryEntryName("com.apple.SwiftUI.filePromises"))
        XCTAssertFalse(TemporaryFileStorageService.isManagedTemporaryEntryName("\(uuid).txt"))
        XCTAssertFalse(TemporaryFileStorageService.isManagedTemporaryEntryName("zip_archive"))
        XCTAssertFalse(TemporaryFileStorageService.isManagedTemporaryEntryName("paste-\(digest.dropLast())"))
        XCTAssertFalse(TemporaryFileStorageService.isManagedTemporaryEntryName("paste-\(String(repeating: "zz", count: 32))"))
    }

    func testPruneRemovesOnlyUnreferencedManagedEntriesCreatedBeforeCutoff() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("TemporaryFileStorageServiceTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }

        func makeEntry(_ name: String) throws -> URL {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("payload.bin")
            try Data([1, 2, 3]).write(to: file)
            return file
        }

        let orphan = try makeEntry(UUID().uuidString)
        let referenced = try makeEntry(UUID().uuidString)
        let foreign = try makeEntry("com.apple.SomethingElse")
        let cutoff = Date().addingTimeInterval(1)
        let late = try makeEntry(UUID().uuidString)
        try fileManager.setAttributes([.creationDate: cutoff.addingTimeInterval(60)],
                                      ofItemAtPath: late.deletingLastPathComponent().path)

        // Bookmarks resolve to /private/var/... while the temporary directory is spelled /var/...;
        // the referenced entry must still match.
        let referencedAsBookmarkResolves = referenced.path.hasPrefix("/var/")
            ? URL(fileURLWithPath: "/private" + referenced.path)
            : referenced
        TemporaryFileStorageService.shared.pruneOrphanedEntries(
            under: root,
            referencedURLs: [referencedAsBookmarkResolves],
            createdBefore: cutoff,
            isManaged: TemporaryFileStorageService.isManagedTemporaryEntryName
        )

        XCTAssertFalse(fileManager.fileExists(atPath: orphan.deletingLastPathComponent().path))
        XCTAssertTrue(fileManager.fileExists(atPath: referenced.path))
        XCTAssertTrue(fileManager.fileExists(atPath: foreign.path))
        XCTAssertTrue(fileManager.fileExists(atPath: late.path))
    }
}
