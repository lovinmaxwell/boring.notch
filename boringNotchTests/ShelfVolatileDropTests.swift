//
//  ShelfVolatileDropTests.swift
//  boringNotchTests
//

import UniformTypeIdentifiers
import XCTest
@testable import boringNotch

final class ShelfVolatileDropTests: XCTestCase {
    private let fileManager = FileManager.default
    private var source: URL!

    override func setUpWithError() throws {
        source = fileManager.temporaryDirectory.appendingPathComponent("staging-\(UUID().uuidString)")
        try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: source)
    }

    /// Outlook and similar apps hand over a file URL into a staging folder they empty later.
    func testFileThatVanishesAfterTheDropStaysOnTheShelf() async throws {
        let item = try await dropStagedFile(policy: .standard)
        try fileManager.removeItem(at: source)

        let resolved = await MainActor.run { item.fileURL }
        let copy = try XCTUnwrap(resolved)
        defer { try? fileManager.removeItem(at: copy.deletingLastPathComponent()) }
        XCTAssertEqual(copy.lastPathComponent, "Invoice.pdf")
        XCTAssertEqual(try Data(contentsOf: copy), Data("pdf".utf8))
        let isTemporary = await MainActor.run { item.isTemporary }
        XCTAssertTrue(isTemporary)
    }

    func testOrdinaryFileIsReferencedNotCopied() async throws {
        let item = try await dropStagedFile(policy: VolatileDropPolicy(ownDirectories: [source]))

        let resolved = await MainActor.run { item.fileURL }
        XCTAssertEqual(
            resolved?.resolvingSymlinksInPath().path,
            source.appendingPathComponent("Invoice.pdf").resolvingSymlinksInPath().path)
        let isTemporary = await MainActor.run { item.isTemporary }
        XCTAssertFalse(isTemporary)
    }

    /// Only what the app created there is left to its own cleanup.
    func testOnlyTheAppsOwnEntriesInItsTemporaryFolderAreExempt() {
        let temporary = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        for name in [UUID().uuidString, "zip_\(UUID().uuidString)"] {
            let file = temporary.appendingPathComponent(name).appendingPathComponent("a.pdf")
            XCTAssertFalse(VolatileDropPolicy.standard.isVolatile(file), name)
        }
        let staged = temporary.appendingPathComponent("TemporaryItems/NSIRD_x/a.pdf")
        XCTAssertTrue(VolatileDropPolicy.standard.isVolatile(staged))
    }

    func testStagingLocationsAreVolatile() {
        let policy = VolatileDropPolicy(ownDirectories: [])
        for path in [
            "/private/var/folders/ab/cd/T/TemporaryItems/NSIRD_x/a.pdf",
            "/var/folders/ab/cd/T/a.pdf",
            "/private/tmp/a.pdf",
            "/Users/me/Library/Caches/com.example.mail/a.pdf",
            "/Users/me/Library/Containers/com.example.mail/Data/tmp/x/a.pdf",
            "/Users/me/Library/Containers/com.example.mail/Data/Library/Caches/a.pdf",
            "/Users/me/Library/Group Containers/ABC.example/Library/Caches/a.pdf",
        ] {
            XCTAssertTrue(policy.isVolatile(URL(fileURLWithPath: path)), path)
        }
    }

    func testUserFoldersAreNotVolatile() {
        let own = URL(fileURLWithPath: "/Users/me/Library/Containers/app/Data/tmp", isDirectory: true)
        let policy = VolatileDropPolicy(ownDirectories: [own])
        for path in [
            "/Users/me/Documents/a.pdf",
            "/Users/me/Downloads/tmp/a.pdf",
            "/Users/me/Desktop/Caches/a.pdf",
            "/Users/me/Library/Mobile Documents/com~apple~CloudDocs/tmp/a.pdf",
            "/Users/me/Library/CloudStorage/OneDrive/Caches/a.pdf",
            "/Users/me/Library/Containers/com.example.mail/Data/Documents/a.pdf",
            "/Volumes/Disk/tmp/a.pdf",
            "/Users/me/Library/Containers/app/Data/tmp/x/a.pdf",
        ] {
            XCTAssertFalse(policy.isVolatile(URL(fileURLWithPath: path)), path)
        }
    }

    private func dropStagedFile(policy: VolatileDropPolicy) async throws -> ShelfItem {
        let file = source.appendingPathComponent("Invoice.pdf")
        try Data("pdf".utf8).write(to: file)
        let provider = NSItemProvider()
        provider.registerItem(forTypeIdentifier: UTType.fileURL.identifier) { completion, _, _ in
            completion?(file as NSURL, nil)
        }
        let items = await ShelfDropService.items(from: [provider], volatility: policy)
        return try XCTUnwrap(items.first)
    }
}
