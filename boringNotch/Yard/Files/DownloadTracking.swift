//
//  DownloadTracking.swift
//  Notchyard
//
//  Recognises browsers' in-progress download files in the Downloads folder
//  and turns folder snapshots into start / finish / cancel events. No I/O
//  here; DownloadsMonitor feeds it what it reads.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The partial-file conventions browsers use while a download runs.
enum PartialDownloadKind: Equatable, Sendable {
    /// Chrome, Edge, Brave, Arc, Vivaldi, Opera: `name.ext.crdownload`.
    case chromium
    /// Safari: a `name.ext.download` bundle holding the data and an Info.plist.
    case safari
    /// Firefox: `name.ext.part`, next to an empty `name.ext` placeholder.
    case firefox

    var suffix: String {
        switch self {
        case .chromium: ".crdownload"
        case .safari: ".download"
        case .firefox: ".part"
        }
    }

    /// Recognises a Downloads entry. Hidden files and bare suffixes are not downloads.
    init?(fileName: String, isDirectory: Bool) {
        guard !fileName.hasPrefix(".") else { return nil }
        let lower = fileName.lowercased()
        if isDirectory {
            guard lower.hasSuffix(".download"), fileName.count > ".download".count else { return nil }
            self = .safari
        } else if lower.hasSuffix(".crdownload"), fileName.count > ".crdownload".count {
            self = .chromium
        } else if lower.hasSuffix(".part"), fileName.count > ".part".count {
            self = .firefox
        } else {
            return nil
        }
    }

    /// The name the file will have when it finishes, or nil while the browser has not chosen it
    /// (Chromium's "Unconfirmed 123456.crdownload").
    func finalName(for fileName: String) -> String? {
        let base = String(fileName.dropLast(suffix.count))
        guard !base.isEmpty else { return nil }
        if self == .chromium, base.hasPrefix("Unconfirmed "), Int(base.dropFirst("Unconfirmed ".count)) != nil {
            return nil
        }
        return base
    }
}

/// One in-progress download as read from disk.
struct PartialDownload: Equatable, Sendable {
    let fileName: String
    let kind: PartialDownloadKind
    var bytesSoFar: Int64
    /// Known for Safari (Info.plist) or when the browser publishes progress.
    var totalBytes: Int64?
    /// Published fraction, when the browser shares one.
    var publishedFraction: Double?

    var finalName: String? { kind.finalName(for: fileName) }

    /// 0…1 when it can be worked out, nil otherwise. Never a guess.
    var fraction: Double? {
        if let publishedFraction, publishedFraction.isFinite, publishedFraction >= 0 {
            return min(1, publishedFraction)
        }
        if let totalBytes, totalBytes > 0 {
            return min(1, max(0, Double(bytesSoFar) / Double(totalBytes)))
        }
        return nil
    }
}

enum SafariDownloadInfo {
    /// Bytes received and expected, from a Safari download bundle's Info.plist.
    static func progress(fromPlist plist: [String: Any]) -> (bytes: Int64, total: Int64?)? {
        guard let bytes = int64(plist["DownloadEntryProgressBytesSoFar"]) else { return nil }
        let total = int64(plist["DownloadEntryProgressTotalToLoad"]).flatMap { $0 > 0 ? $0 : nil }
        return (bytes, total)
    }

    private static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let number as NSNumber: number.int64Value
        case let string as String: Int64(string)
        default: nil
        }
    }
}

/// What changed between two folder snapshots.
enum DownloadEvent: Equatable {
    case started(PartialDownload)
    case progressed(PartialDownload)
    /// `finalName` is the finished file in the Downloads folder.
    case finished(partialName: String, finalName: String)
    case cancelled(partialName: String)
}

struct DownloadTracker {
    private(set) var active: [String: PartialDownload] = [:]

    /// `finishedFileSize(name)` returns the size of a regular file in Downloads, or nil when there is none.
    /// A download counts as finished only when its final file exists and is not empty
    /// (Firefox leaves an empty placeholder while it works and after a cancel).
    mutating func update(
        with snapshot: [PartialDownload],
        finishedFileSize: (String) -> Int64?
    ) -> [DownloadEvent] {
        var events: [DownloadEvent] = []
        let current = Dictionary(snapshot.map { ($0.fileName, $0) }, uniquingKeysWith: { first, _ in first })

        for name in active.keys.sorted() where current[name] == nil {
            guard let previous = active[name] else { continue }
            if let finalName = previous.finalName, let size = finishedFileSize(finalName), size > 0 {
                events.append(.finished(partialName: name, finalName: finalName))
            } else {
                events.append(.cancelled(partialName: name))
            }
        }
        for download in snapshot.sorted(by: { $0.fileName < $1.fileName }) {
            if let previous = active[download.fileName] {
                if previous != download { events.append(.progressed(download)) }
            } else {
                events.append(.started(download))
            }
        }
        active = current
        return events
    }
}

enum DownloadByteFormatter {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
