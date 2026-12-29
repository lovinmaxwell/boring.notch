//
//  ShelfDropLossTests.swift
//  boringNotchTests
//

import UniformTypeIdentifiers
import XCTest
@testable import boringNotch

final class ShelfDropLossTests: XCTestCase {
    /// A dropped mail attachment can advertise a file URL that is not there while still being
    /// able to deliver its bytes. The drop must not be discarded.
    func testUnusableFileURLFallsBackToTheFileRepresentation() async throws {
        let fileManager = FileManager.default
        let source = fileManager.temporaryDirectory.appendingPathComponent("drop-source-\(UUID().uuidString)")
        try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: source) }
        let attachment = source.appendingPathComponent("Invoice.pdf")
        try Data("pdf".utf8).write(to: attachment)

        let provider = NSItemProvider()
        provider.suggestedName = "Invoice.pdf"
        provider.registerFileRepresentation(
            forTypeIdentifier: UTType.pdf.identifier, fileOptions: [], visibility: .all
        ) { done in
            done(attachment, false, nil)
            return nil
        }
        register(fileURL: source.appendingPathComponent("missing.pdf"), on: provider)

        let items = await ShelfDropService.items(from: [provider])

        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        let resolved = await MainActor.run { item.fileURL }
        let copy = try XCTUnwrap(resolved)
        defer { try? fileManager.removeItem(at: copy.deletingLastPathComponent()) }
        XCTAssertEqual(copy.lastPathComponent, "Invoice.pdf")
        XCTAssertEqual(try Data(contentsOf: copy), Data("pdf".utf8))
    }

    /// With only a dead file URL there is nothing to recover; the URL text must not become a file.
    func testUnusableFileURLAloneAddsNothing() async {
        let provider = NSItemProvider()
        register(fileURL: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/gone.pdf"), on: provider)

        let items = await ShelfDropService.items(from: [provider])

        XCTAssertTrue(items.isEmpty)
    }

    /// A provider's suggested name comes from the dragging app and must stay one path component.
    func testSuggestedNamesCannotLeaveTheDropFolder() async throws {
        XCTAssertEqual(TemporaryFileStorageService.safeFilename("../../etc/passwd", fallback: "x"), "passwd")
        XCTAssertEqual(TemporaryFileStorageService.safeFilename("..", fallback: "x"), "x")
        XCTAssertEqual(TemporaryFileStorageService.safeFilename("/", fallback: "x"), "x")
        XCTAssertEqual(TemporaryFileStorageService.safeFilename("", fallback: "x"), "x")
        XCTAssertEqual(TemporaryFileStorageService.safeFilename(nil, fallback: "x"), "x")
        XCTAssertEqual(TemporaryFileStorageService.safeFilename("Invoice.pdf", fallback: "x"), "Invoice.pdf")

        let created = await TemporaryFileStorageService.shared.createTempFile(
            for: .data(Data("d".utf8), suggestedName: "../../escaped-\(UUID().uuidString)"))
        let url = try XCTUnwrap(created)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(
            url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path,
            URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path)
    }

    /// The app that received a drag may still be reading the file after the shelf item is gone.
    @MainActor
    func testRemovingADraggedOutItemKeepsItsTemporaryFile() async throws {
        let created = await TemporaryFileStorageService.shared.createTempFile(
            for: .data(Data("dragged".utf8), suggestedName: "dragged.txt"))
        let url = try XCTUnwrap(created)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let item = ShelfItem(kind: .file(bookmark: try Bookmark(url: url).data), isTemporary: true)
        let shelf = ShelfStateViewModel.shared
        shelf.add([item])

        shelf.remove(item, keepingStoredData: true)

        XCTAssertFalse(shelf.items.contains { $0.id == item.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    private func register(fileURL: URL, on provider: NSItemProvider) {
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.fileURL.identifier, visibility: .all
        ) { done in
            done(fileURL.dataRepresentation, nil)
            return nil
        }
    }
}
