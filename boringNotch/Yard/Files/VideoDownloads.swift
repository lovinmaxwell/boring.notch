//
//  VideoDownloads.swift
//  Notchyard
//
//  Video link downloads, app side: the switch, the helper calls, the jobs and
//  their closed-notch progress. The helper does the downloading with yt-dlp
//  and ffmpeg, which it installs and verifies itself; the app only passes a
//  link, a quality, trim times and a job id.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Combine
import Defaults
import Foundation

// MARK: - Helper calls

extension XPCHelperClient {
    func installVideoTools(update: Bool) async -> VideoToolsReply {
        do {
            let service = ensureRemoteService()
            let data: Data = try await service.withContinuation { service, continuation in
                if update {
                    service.updateVideoTools { continuation.resume(returning: $0) }
                } else {
                    service.installVideoTools { continuation.resume(returning: $0) }
                }
            }
            return VideoToolsClient.decode(data) ?? VideoToolsReply(error: String(localized: "The helper did not answer."))
        } catch {
            return VideoToolsReply(error: String(localized: "The helper is not available."))
        }
    }

    func removeVideoTools() async -> Bool {
        do {
            let service = ensureRemoteService()
            return try await service.withContinuation { service, continuation in
                service.removeVideoTools { continuation.resume(returning: $0) }
            }
        } catch {
            return false
        }
    }

    func videoInfo(link: String) async -> VideoInfoReply {
        do {
            let service = ensureRemoteService()
            let data: Data = try await service.withContinuation { service, continuation in
                service.videoInfo(link) { continuation.resume(returning: $0) }
            }
            return VideoToolsClient.decode(data) ?? VideoInfoReply(error: String(localized: "The helper did not answer."))
        } catch {
            return VideoInfoReply(error: String(localized: "The helper is not available."))
        }
    }

    func startVideoDownload(jobID: String, link: String, quality: VideoQuality, trim: VideoTrim) async -> VideoDownloadReply {
        do {
            let service = ensureRemoteService()
            let data: Data = try await service.withContinuation { service, continuation in
                service.startVideoDownload(jobID, link: link, quality: quality.rawValue, trimStart: trim.start, trimEnd: trim.end) {
                    continuation.resume(returning: $0)
                }
            }
            return VideoToolsClient.decode(data) ?? VideoDownloadReply(error: String(localized: "The helper did not answer."))
        } catch {
            return VideoDownloadReply(error: String(localized: "The helper is not available."))
        }
    }

    func cancelVideoDownload(jobID: String) async {
        let service = ensureRemoteService()
        _ = try? await service.withContinuation { service, continuation in
            service.cancelVideoDownload(jobID) { continuation.resume(returning: $0) }
        }
    }

    /// The helper's own check that the tools' confinement holds and cancelling stops them.
    func checkVideoTools() async -> VideoToolsCheckReply {
        do {
            let service = ensureRemoteService()
            let data: Data = try await service.withContinuation { service, continuation in
                service.checkVideoTools { continuation.resume(returning: $0) }
            }
            return VideoToolsClient.decode(data) ?? VideoToolsCheckReply(error: String(localized: "The helper did not answer."))
        } catch {
            return VideoToolsCheckReply(error: String(localized: "The helper is not available."))
        }
    }
}

extension NotificationXPCDelegate {
    func videoDownloadDidProgress(_ jobID: String, fraction: Double, stage: String) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                VideoDownloadCenter.shared.receiveProgress(jobID: jobID, fraction: fraction, stage: stage)
            }
        }
    }
}

enum VideoToolsClient {
    static func decode<T: Decodable>(_ data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    /// The same folder the helper installs into.
    static var layout: VideoToolsLayout? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let bundleID = Bundle.main.bundleIdentifier else { return nil }
        return VideoToolsLayout(applicationSupport: support, bundleIdentifier: bundleID)
    }
}

// MARK: - Tools

@MainActor
final class VideoToolsManager: ObservableObject {
    static let shared = VideoToolsManager()

    @Published private(set) var manifest: VideoToolsManifest?
    @Published private(set) var isBusy = false
    @Published private(set) var lastError: String?

    private init() {
        manifest = VideoToolsClient.layout?.readManifest()
    }

    var isInstalled: Bool { manifest != nil }

    func install() { run(update: false) }
    func update() { run(update: true) }

    private func run(update: Bool) {
        guard Defaults[.videoDownloadsEnabled], !isBusy else { return }
        isBusy = true
        lastError = nil
        Task {
            let reply = await XPCHelperClient.shared.installVideoTools(update: update)
            manifest = reply.manifest ?? VideoToolsClient.layout?.readManifest()
            lastError = reply.error
            isBusy = false
        }
    }

    func remove() {
        guard !isBusy else { return }
        isBusy = true
        lastError = nil
        Task {
            VideoDownloadCenter.shared.cancelAll()
            let removed = await XPCHelperClient.shared.removeVideoTools()
            manifest = VideoToolsClient.layout?.readManifest()
            if !removed { lastError = String(localized: "Could not remove the video tools.") }
            isBusy = false
        }
    }
}

// MARK: - Jobs

@MainActor
final class VideoDownloadCenter: ObservableObject {
    static let shared = VideoDownloadCenter()

    struct Job: Identifiable, Equatable {
        enum State: Equatable {
            case running
            case finished
            case failed(String)
        }

        let id: String
        let link: String
        var title: String
        /// 0…1, or nil while unknown.
        var fraction: Double?
        var stage: String = "downloading"
        var state: State = .running
    }

    @Published private(set) var jobs: [Job] = []
    static let activityID = LiveActivityID(namespace: "notchyard.files", name: "video")
    private var registration: NotchActivityRegistration?

    private init() {}

    var runningJobs: [Job] { jobs.filter { $0.state == .running } }

    func start(link: String, title: String?, quality: VideoQuality, trim: VideoTrim) {
        guard Defaults[.videoDownloadsEnabled], VideoToolsManager.shared.isInstalled,
              let link = VideoLinkValidator.validate(link) else { return }
        let jobID = UUID().uuidString
        jobs.append(Job(id: jobID, link: link, title: title ?? URL(string: link)?.host ?? link))
        updateActivity()
        Task {
            let reply = await XPCHelperClient.shared.startVideoDownload(jobID: jobID, link: link, quality: quality, trim: trim)
            finish(jobID: jobID, reply: reply)
        }
    }

    func cancel(_ job: Job) {
        Task { await XPCHelperClient.shared.cancelVideoDownload(jobID: job.id) }
    }

    func cancelAll() {
        runningJobs.forEach(cancel)
    }

    func receiveProgress(jobID: String, fraction: Double, stage: String) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }), jobs[index].state == .running else { return }
        jobs[index].fraction = fraction >= 0 ? min(1, fraction) : nil
        jobs[index].stage = stage
    }

    private func finish(jobID: String, reply: VideoDownloadReply) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        let jobFolder = VideoToolsClient.layout?.jobDirectory(jobID)
        defer { jobFolder.map { try? FileManager.default.removeItem(at: $0) } }
        if let relative = reply.relativePath, let jobFolder, let item = shelve(jobFolder.appendingPathComponent(relative)) {
            ShelfStateViewModel.shared.add([item])
            jobs[index].state = .finished
        } else {
            jobs[index].state = .failed(reply.error ?? String(localized: "The download failed."))
        }
        jobs[index].fraction = 1
        updateActivity()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(FileConversionCenter.resultLingerSeconds))
            self?.jobs.removeAll { $0.id == jobID }
            self?.updateActivity()
        }
    }

    /// Moves the result out of the job folder into the Shelf's temporary storage.
    private func shelve(_ file: URL) -> ShelfItem? {
        guard FileManager.default.fileExists(atPath: file.path),
              let destination = try? FileConverter.makeOutputURL(fileName: file.lastPathComponent),
              (try? FileManager.default.moveItem(at: file, to: destination)) != nil,
              let bookmark = try? Bookmark(url: destination) else { return nil }
        return ShelfItem(kind: .file(bookmark: bookmark.data), isTemporary: true)
    }

    private func updateActivity() {
        guard !jobs.isEmpty else {
            registration?.unregister()
            registration = nil
            return
        }
        guard registration == nil else { return }
        let activity = AnyNotchLiveActivity(
            descriptor: LiveActivityDescriptor(id: Self.activityID, priority: 45),
            leading: { context in VideoDownloadActivityLeading(context: context) },
            trailing: { context in VideoDownloadActivityTrailing(context: context) }
        )
        registration = try? LiveActivityCenter.shared.register(activity)
    }
}

// MARK: - Finding a link

enum VideoLinkOffer {
    /// How long a copied link is offered.
    static let freshness: TimeInterval = 30 * 60

    /// The newest link in the clipboard history, while it is fresh.
    static func link(in items: [ClipboardItem], now: Date = Date()) -> String? {
        guard let newest = items.max(by: { $0.createdAt < $1.createdAt }),
              now.timeIntervalSince(newest.createdAt) < freshness else { return nil }
        let candidate: String
        switch newest.kind {
        case .link(let url): candidate = url.absoluteString
        case .text(let text): candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        default: return nil
        }
        return VideoLinkValidator.validate(candidate)
    }
}
