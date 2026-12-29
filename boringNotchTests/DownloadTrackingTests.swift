//
//  DownloadTrackingTests.swift
//  boringNotchTests
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import XCTest
@testable import boringNotch

final class DownloadTrackingTests: XCTestCase {
    // MARK: Recognising partial files

    func testBrowsersPartialFilesAreRecognised() {
        XCTAssertEqual(PartialDownloadKind(fileName: "report.pdf.crdownload", isDirectory: false), .chromium)
        XCTAssertEqual(PartialDownloadKind(fileName: "movie.mp4.download", isDirectory: true), .safari)
        XCTAssertEqual(PartialDownloadKind(fileName: "setup.dmg.part", isDirectory: false), .firefox)
        XCTAssertEqual(PartialDownloadKind(fileName: "ARCHIVE.ZIP.CRDOWNLOAD", isDirectory: false), .chromium)
    }

    func testOrdinaryAndHiddenFilesAreNotDownloads() {
        XCTAssertNil(PartialDownloadKind(fileName: "report.pdf", isDirectory: false))
        XCTAssertNil(PartialDownloadKind(fileName: ".crdownload", isDirectory: false))
        XCTAssertNil(PartialDownloadKind(fileName: ".com.google.Chrome.abc123", isDirectory: false))
        XCTAssertNil(PartialDownloadKind(fileName: ".part", isDirectory: false))
        // A Safari bundle is a folder; a plain file with that suffix is not one.
        XCTAssertNil(PartialDownloadKind(fileName: "notes.download", isDirectory: false))
        XCTAssertNil(PartialDownloadKind(fileName: "project", isDirectory: true))
    }

    func testFinalNamesDropTheSuffixUntilChromeHasChosenOne() {
        XCTAssertEqual(PartialDownloadKind.chromium.finalName(for: "report.pdf.crdownload"), "report.pdf")
        XCTAssertEqual(PartialDownloadKind.safari.finalName(for: "movie.mp4.download"), "movie.mp4")
        XCTAssertEqual(PartialDownloadKind.firefox.finalName(for: "setup.dmg.part"), "setup.dmg")
        XCTAssertNil(PartialDownloadKind.chromium.finalName(for: "Unconfirmed 482913.crdownload"))
        XCTAssertEqual(PartialDownloadKind.chromium.finalName(for: "Unconfirmed notes.txt.crdownload"), "Unconfirmed notes.txt")
    }

    // MARK: Progress

    func testFractionComesFromPublishedProgressThenKnownTotalElseUnknown() {
        var download = PartialDownload(fileName: "a.zip.crdownload", kind: .chromium, bytesSoFar: 50)
        XCTAssertNil(download.fraction, "no total and nothing published: no guess")
        download.totalBytes = 200
        XCTAssertEqual(download.fraction, 0.25)
        download.publishedFraction = 0.4
        XCTAssertEqual(download.fraction, 0.4)
        download.publishedFraction = .nan
        XCTAssertEqual(download.fraction, 0.25)
        download.totalBytes = 0
        download.publishedFraction = nil
        XCTAssertNil(download.fraction)
        download.totalBytes = 10
        XCTAssertEqual(download.fraction, 1, "a file larger than announced never shows more than 100%")
    }

    func testSafariInfoPlistProgress() throws {
        let plist: [String: Any] = [
            "DownloadEntryProgressBytesSoFar": NSNumber(value: 1_048_576),
            "DownloadEntryProgressTotalToLoad": NSNumber(value: 4_194_304),
            "DownloadEntryURL": "https://example.com/file.zip",
        ]
        let progress = try XCTUnwrap(SafariDownloadInfo.progress(fromPlist: plist))
        XCTAssertEqual(progress.bytes, 1_048_576)
        XCTAssertEqual(progress.total, 4_194_304)

        let unknownTotal = try XCTUnwrap(SafariDownloadInfo.progress(fromPlist: [
            "DownloadEntryProgressBytesSoFar": "10", "DownloadEntryProgressTotalToLoad": NSNumber(value: -1),
        ]))
        XCTAssertEqual(unknownTotal.bytes, 10)
        XCTAssertNil(unknownTotal.total)
        XCTAssertNil(SafariDownloadInfo.progress(fromPlist: ["DownloadEntryURL": "x"]))
    }

    // MARK: Tracker

    func testStartProgressAndFinish() {
        var tracker = DownloadTracker()
        let start = PartialDownload(fileName: "a.zip.crdownload", kind: .chromium, bytesSoFar: 10)
        XCTAssertEqual(tracker.update(with: [start]) { _ in nil }, [.started(start)])
        XCTAssertEqual(tracker.update(with: [start]) { _ in nil }, [], "unchanged size is not an event")

        var later = start
        later.bytesSoFar = 90
        XCTAssertEqual(tracker.update(with: [later]) { _ in nil }, [.progressed(later)])

        let events = tracker.update(with: []) { name in name == "a.zip" ? 100 : nil }
        XCTAssertEqual(events, [.finished(partialName: "a.zip.crdownload", finalName: "a.zip")])
        XCTAssertTrue(tracker.active.isEmpty)
    }

    func testPartialFileThatVanishesWithoutAResultWasCancelled() {
        var tracker = DownloadTracker()
        _ = tracker.update(with: [PartialDownload(fileName: "b.dmg.part", kind: .firefox, bytesSoFar: 5)]) { _ in nil }
        // Firefox leaves an empty placeholder with the final name.
        let events = tracker.update(with: []) { name in name == "b.dmg" ? 0 : nil }
        XCTAssertEqual(events, [.cancelled(partialName: "b.dmg.part")])
    }

    func testChromeRenamingUnconfirmedToTheRealNameIsANewDownload() {
        var tracker = DownloadTracker()
        let unconfirmed = PartialDownload(fileName: "Unconfirmed 1234.crdownload", kind: .chromium, bytesSoFar: 1)
        _ = tracker.update(with: [unconfirmed]) { _ in nil }
        let named = PartialDownload(fileName: "photo.jpg.crdownload", kind: .chromium, bytesSoFar: 2)
        let events = tracker.update(with: [named]) { _ in 5 }
        XCTAssertEqual(events, [.cancelled(partialName: "Unconfirmed 1234.crdownload"), .started(named)])
    }

    func testSeveralDownloadsAreReportedInNameOrder() {
        var tracker = DownloadTracker()
        let a = PartialDownload(fileName: "a.part", kind: .firefox, bytesSoFar: 1)
        let b = PartialDownload(fileName: "b.crdownload", kind: .chromium, bytesSoFar: 1)
        XCTAssertEqual(tracker.update(with: [b, a]) { _ in nil }, [.started(a), .started(b)])
        let events = tracker.update(with: []) { _ in 1 }
        XCTAssertEqual(events, [.finished(partialName: "a.part", finalName: "a"), .finished(partialName: "b.crdownload", finalName: "b")])
    }
}
