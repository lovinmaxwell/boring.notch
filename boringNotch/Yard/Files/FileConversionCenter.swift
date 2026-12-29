//
//  FileConversionCenter.swift
//  Notchyard
//
//  Runs conversions, shows their progress on the closed notch and puts the
//  results on the Shelf.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class FileConversionCenter: ObservableObject {
    static let shared = FileConversionCenter()

    struct Job: Identifiable, Equatable {
        enum State: Equatable {
            case running
            case finished(outputCount: Int)
            case failed(String)
        }

        let id = UUID()
        let title: String
        let target: FileConversionTarget
        var progress: Double = 0
        var state: State = .running
    }

    @Published private(set) var jobs: [Job] = []

    /// How long a finished or failed job stays on the notch.
    static let resultLingerSeconds: Double = 4

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var registration: NotchActivityRegistration?
    static let activityID = LiveActivityID(namespace: "notchyard.files", name: "convert")

    private init() {}

    var runningJobs: [Job] { jobs.filter { $0.state == .running } }

    /// Average progress of the running jobs, 0…1.
    var overallProgress: Double {
        let running = runningJobs
        guard !running.isEmpty else { return 1 }
        return running.map(\.progress).reduce(0, +) / Double(running.count)
    }

    // MARK: Targets

    static var writableImageTypes: Set<String> {
        Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
    }

    nonisolated static func contentType(of url: URL) -> UTType? {
        (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            ?? UTType(filenameExtension: url.pathExtension)
    }

    func targets(for urls: [URL]) -> [FileConversionTarget] {
        let types = urls.compactMap(Self.contentType(of:))
        guard types.count == urls.count else { return [] }
        return FileConversionMatrix.commonTargets(for: types, writableImageTypes: Self.writableImageTypes)
    }

    // MARK: Running

    func convert(_ urls: [URL], to target: FileConversionTarget, mp3Bitrate: MP3Bitrate = .standard) {
        guard !urls.isEmpty else { return }
        let format = target == .mp3 ? "MP3 \(mp3Bitrate.displayName)" : target.displayName
        let title = urls.count == 1
            ? "\(urls[0].lastPathComponent) → \(format)"
            : String(localized: "\(urls.count) files → \(format)")
        let job = Job(title: title, target: target)
        jobs.append(job)
        updateActivity()

        let id = job.id
        tasks[id] = Task { [weak self] in
            do {
                let outputs = try await Self.run(urls, to: target, mp3Bitrate: mp3Bitrate) { value in
                    Task { @MainActor in self?.setProgress(value, for: id) }
                }
                self?.finish(id, outputs: outputs)
            } catch is CancellationError {
                self?.fail(id, message: FileConversionError.cancelled.localizedDescription)
            } catch {
                Log.shelf.error("Conversion failed: \(error.localizedDescription)")
                self?.fail(id, message: error.localizedDescription)
            }
        }
    }

    func cancelAll() {
        tasks.values.forEach { $0.cancel() }
    }

    private func setProgress(_ value: Double, for id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].state == .running else { return }
        jobs[index].progress = min(1, max(jobs[index].progress, value))
    }

    private func finish(_ id: UUID, outputs: [URL]) {
        tasks[id] = nil
        let items = outputs.compactMap { url -> ShelfItem? in
            guard let bookmark = try? Bookmark(url: url) else { return nil }
            return ShelfItem(kind: .file(bookmark: bookmark.data), isTemporary: true)
        }
        ShelfStateViewModel.shared.add(items)
        setState(.finished(outputCount: items.count), for: id)
    }

    private func fail(_ id: UUID, message: String) {
        tasks[id] = nil
        setState(.failed(message), for: id)
    }

    private func setState(_ state: Job.State, for id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].state = state
        jobs[index].progress = 1
        updateActivity()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.resultLingerSeconds))
            self?.jobs.removeAll { $0.id == id }
            self?.updateActivity()
        }
    }

    // MARK: Closed-notch activity

    private func updateActivity() {
        guard !jobs.isEmpty else {
            registration?.unregister()
            registration = nil
            return
        }
        guard registration == nil else { return }
        let activity = AnyNotchLiveActivity(
            descriptor: LiveActivityDescriptor(id: Self.activityID, priority: 50),
            leading: { context in FileConversionActivityLeading(context: context) },
            trailing: { context in FileConversionActivityTrailing(context: context) }
        )
        do {
            registration = try LiveActivityCenter.shared.register(activity)
        } catch {
            Log.shelf.error("Could not show the conversion activity: \(String(describing: error))")
        }
    }

    // MARK: Work

    /// Converts each file (or combines images into one PDF) and returns the outputs.
    nonisolated static func run(
        _ urls: [URL],
        to target: FileConversionTarget,
        mp3Bitrate: MP3Bitrate = .standard,
        progress: @escaping FileConversionProgress
    ) async throws -> [URL] {
        let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }

        let kinds = urls.compactMap { contentType(of: $0).flatMap(FileConversionSourceKind.init(type:)) }
        if FileConversionMatrix.combinesIntoOneFile(target: target, kinds: kinds) {
            let name = urls.count == 1
                ? FileConversionMatrix.outputFileName(for: urls[0], target: .pdf)
                : String(localized: "Images.pdf")
            guard let url = try await ImageProcessingService.shared.createPDF(from: urls, outputName: name) else {
                throw FileConversionError.failed(String(localized: "Could not create the PDF."))
            }
            progress(1)
            return [url]
        }

        var outputs: [URL] = []
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            let base = Double(index) / Double(urls.count)
            let share = 1 / Double(urls.count)
            let output = try await convertOne(url, to: target, mp3Bitrate: mp3Bitrate) { value in
                progress(base + value * share)
            }
            outputs.append(output)
        }
        return outputs
    }

    nonisolated private static func convertOne(
        _ source: URL,
        to target: FileConversionTarget,
        mp3Bitrate: MP3Bitrate,
        progress: @escaping FileConversionProgress
    ) async throws -> URL {
        guard let type = contentType(of: source), let kind = FileConversionSourceKind(type: type) else {
            throw FileConversionError.unreadable(source.lastPathComponent)
        }
        if target.isImageFormat {
            return try await convertImage(source, to: target)
        }
        let output = try FileConverter.makeOutputURL(fileName: FileConversionMatrix.outputFileName(for: source, target: target))
        do {
            switch (kind, target) {
            case (_, .mp4), (_, .mov), (_, .m4a):
                try await FileConverter.export(source, to: target, output: output, progress: progress)
            case (_, .wav), (_, .aiff):
                try await FileConverter.writePCM(source, to: target, output: output, progress: progress)
            case (_, .mp3):
                try await MP3Encoder.encode(source, output: output, bitrate: mp3Bitrate, progress: progress)
            case (.video, .gif):
                try await FileConverter.writeGIF(source, output: output, progress: progress)
            case (.image, .pdf):
                guard let url = try await ImageProcessingService.shared.createPDF(
                    from: [source], outputName: output.lastPathComponent
                ) else { throw FileConversionError.failed(String(localized: "Could not create the PDF.")) }
                try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
                progress(1)
                return url
            case (.text, .pdf):
                try await FileConverter.writePDF(fromText: source, output: output)
            case (_, .txt):
                try await FileConverter.writePlainText(source, output: output)
            default:
                throw FileConversionError.exportUnavailable
            }
        } catch {
            try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
            throw error
        }
        progress(1)
        return output
    }

    /// Reuses the shelf's image converter with its default quality.
    nonisolated private static func convertImage(_ source: URL, to target: FileConversionTarget) async throws -> URL {
        let format = await MainActor.run {
            ImageProcessingService.shared.availableConversionFormats()
                .first { $0.utType.identifier == target.utType.identifier }
        }
        guard let format else { throw FileConversionError.exportUnavailable }
        let options = ImageConversionOptions(format: format, compressionQuality: 0.9, maxDimension: nil, preserveMetadata: true)
        guard let url = try await ImageProcessingService.shared.convertImage(from: source, options: options) else {
            throw FileConversionError.failed(String(localized: "Could not convert the image."))
        }
        return url
    }
}
