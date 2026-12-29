//
//  DownloadsMonitor.swift
//  Notchyard
//
//  Watches the Downloads folder, only while the user has switched the
//  downloads activity on, for browsers' in-progress files. It reads file
//  names, sizes, Safari's progress Info.plist and the progress browsers
//  publish for Finder; it never opens the downloaded data.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Combine
import Defaults
import Foundation

@MainActor
final class DownloadsMonitor: ObservableObject {
    static let shared = DownloadsMonitor()

    struct Finished: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        let finishedAt: Date
        var name: String { url.lastPathComponent }
    }

    /// Running downloads, by partial file name order.
    @Published private(set) var running: [PartialDownload] = []
    /// Downloads that finished recently, newest first.
    @Published private(set) var finished: [Finished] = []

    /// How long the finished tick stays on the closed notch.
    static let finishedTickSeconds: Double = 6
    /// How long the finished card with its buttons is offered in the open notch.
    static let finishedCardSeconds: Double = 20

    static let activityID = LiveActivityID(namespace: "notchyard.files", name: "downloads")

    private var tracker = DownloadTracker()
    private var directorySource: DispatchSourceFileSystemObject?
    private var pollTimer: Timer?
    private var progressSubscriber: Any?
    /// Fractions browsers publish, keyed by standardized file path.
    private var published: [String: Double] = [:]
    private var progressObservations: [String: NSKeyValueObservation] = [:]
    private var registration: NotchActivityRegistration?
    private var settingObserver: Defaults.Observation?
    private var expiryTask: Task<Void, Never>?

    private init() {}

    /// The real Downloads folder. In the sandbox the container's Downloads is a symlink to it.
    static var downloadsURL: URL? {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath()
    }

    /// Starts or stops with the setting.
    func activate() {
        guard settingObserver == nil else { return }
        settingObserver = Defaults.observe(.downloadsActivity) { [weak self] change in
            Task { @MainActor in
                change.newValue ? self?.start() : self?.stop()
            }
        }
    }

    var isWatching: Bool { directorySource != nil }

    private func start() {
        guard directorySource == nil, let folder = Self.downloadsURL else { return }
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else {
            Log.shelf.error("Downloads activity: cannot watch the Downloads folder (errno \(errno))")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.rescan() }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        directorySource = source

        progressSubscriber = Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
            let path = progress.fileURL?.standardizedFileURL.path
            let box = ProgressBox(progress)
            Task { @MainActor in self?.observe(box, path: path) }
            return {
                Task { @MainActor in self?.forget(path: path) }
            }
        }
        rescan()
    }

    private func stop() {
        directorySource?.cancel()
        directorySource = nil
        pollTimer?.invalidate()
        pollTimer = nil
        if let progressSubscriber { Progress.removeSubscriber(progressSubscriber) }
        progressSubscriber = nil
        progressObservations.removeAll()
        published.removeAll()
        tracker = DownloadTracker()
        running = []
        finished = []
        expiryTask?.cancel()
        updateActivity()
    }

    // MARK: Published progress

    private func observe(_ box: ProgressBox, path: String?) {
        guard let path else { return }
        published[path] = box.progress.fractionCompleted
        progressObservations[path] = box.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = progress.fractionCompleted
            // The once-a-second poll picks this up; rescanning on every tick would list the folder constantly.
            Task { @MainActor in self?.published[path] = fraction }
        }
        rescan()
    }

    private func forget(path: String?) {
        guard let path else { return }
        published[path] = nil
        progressObservations[path] = nil
    }

    // MARK: Scanning

    private func rescan() {
        guard let folder = Self.downloadsURL, isWatching else { return }
        let fileManager = FileManager.default
        let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        var snapshot: [PartialDownload] = []
        for name in names where !name.hasPrefix(".") {
            var isDirectory: ObjCBool = false
            let url = folder.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  let kind = PartialDownloadKind(fileName: name, isDirectory: isDirectory.boolValue) else { continue }
            snapshot.append(read(url: url, name: name, kind: kind))
        }
        let events = tracker.update(with: snapshot) { name in
            let url = folder.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { return nil }
            return Int64(values.fileSize ?? 0)
        }
        for event in events {
            if case .finished(_, let finalName) = event {
                finished.insert(Finished(url: folder.appendingPathComponent(finalName), finishedAt: Date()), at: 0)
            }
        }
        running = snapshot.sorted { $0.fileName < $1.fileName }
        schedulePolling()
        if !events.isEmpty { scheduleExpiry() }
        updateActivity()
    }

    private func read(url: URL, name: String, kind: PartialDownloadKind) -> PartialDownload {
        var download = PartialDownload(fileName: name, kind: kind, bytesSoFar: 0)
        switch kind {
        case .safari:
            let plistURL = url.appendingPathComponent("Info.plist")
            if let data = try? Data(contentsOf: plistURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let progress = SafariDownloadInfo.progress(fromPlist: plist) {
                download.bytesSoFar = progress.bytes
                download.totalBytes = progress.total
            } else {
                download.bytesSoFar = Self.directorySize(url)
            }
        case .chromium, .firefox:
            download.bytesSoFar = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        let candidates = [url, download.finalName.map { url.deletingLastPathComponent().appendingPathComponent($0) }]
        download.publishedFraction = candidates.compactMap { $0.flatMap { published[$0.standardizedFileURL.path] } }.first
        return download
    }

    private static func directorySize(_ url: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    /// Writing into a file does not touch the folder, so sizes are re-read once a second while something runs.
    private func schedulePolling() {
        if running.isEmpty {
            pollTimer?.invalidate()
            pollTimer = nil
        } else if pollTimer == nil {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.rescan() }
            }
        }
    }

    // MARK: Finished cards

    var hasFinishedTick: Bool {
        finished.contains { Date().timeIntervalSince($0.finishedAt) < Self.finishedTickSeconds }
    }

    /// Finished downloads still offered in the open notch.
    var cardDownloads: [Finished] {
        finished.filter { Date().timeIntervalSince($0.finishedAt) < Self.finishedCardSeconds }
    }

    func dismiss(_ download: Finished) {
        finished.removeAll { $0.id == download.id }
        updateActivity()
    }

    func dismissAll() {
        finished.removeAll()
        updateActivity()
    }

    func open(_ download: Finished) {
        NSWorkspace.shared.open(download.url)
        dismiss(download)
    }

    func reveal(_ download: Finished) {
        NSWorkspace.shared.activateFileViewerSelecting([download.url])
        dismiss(download)
    }

    /// The Downloads entitlement is read-only, so when the file cannot be bookmarked
    /// the Shelf gets its own copy.
    func addToShelf(_ download: Finished) {
        let url = download.url
        if let bookmark = try? Bookmark(url: url) {
            ShelfStateViewModel.shared.add([ShelfItem(kind: .file(bookmark: bookmark.data))])
        } else if let copy = try? FileConverter.makeOutputURL(fileName: url.lastPathComponent),
                  (try? FileManager.default.copyItem(at: url, to: copy)) != nil,
                  let bookmark = try? Bookmark(url: copy) {
            ShelfStateViewModel.shared.add([ShelfItem(kind: .file(bookmark: bookmark.data), isTemporary: true)])
        } else {
            NSSound.beep()
            return
        }
        dismiss(download)
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.finishedTickSeconds + 0.1))
            self?.updateActivity()
            try? await Task.sleep(for: .seconds(Self.finishedCardSeconds - Self.finishedTickSeconds))
            guard let self, !Task.isCancelled else { return }
            self.finished.removeAll { Date().timeIntervalSince($0.finishedAt) >= Self.finishedCardSeconds }
            self.updateActivity()
        }
    }

    // MARK: Closed-notch activity

    private func updateActivity() {
        guard !running.isEmpty || hasFinishedTick else {
            registration?.unregister()
            registration = nil
            return
        }
        guard registration == nil else { return }
        let activity = AnyNotchLiveActivity(
            descriptor: LiveActivityDescriptor(id: Self.activityID, priority: 40),
            leading: { context in DownloadsActivityLeading(context: context) },
            trailing: { context in DownloadsActivityTrailing(context: context) }
        )
        do {
            registration = try LiveActivityCenter.shared.register(activity)
        } catch {
            Log.shelf.error("Could not show the downloads activity: \(String(describing: error))")
        }
    }
}

/// Progress objects arrive on an arbitrary thread; only their fraction is read.
private final class ProgressBox: @unchecked Sendable {
    let progress: Progress
    init(_ progress: Progress) { self.progress = progress }
}
