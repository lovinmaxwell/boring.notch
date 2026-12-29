//
//  FileConverter.swift
//  Notchyard
//
//  Runs one conversion with system frameworks only: AVFoundation for video
//  and audio, ImageIO for GIF and images, PDFKit and Core Text for documents.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
@preconcurrency import AVFoundation
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum FileConversionError: LocalizedError {
    case unreadable(String)
    case noVideoTrack
    case noAudioTrack
    case exportUnavailable
    case failed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): String(localized: "Could not read \(name).")
        case .noVideoTrack: String(localized: "The file has no video.")
        case .noAudioTrack: String(localized: "The file has no sound.")
        case .exportUnavailable: String(localized: "This file cannot be converted to that format.")
        case .failed(let reason): reason
        case .cancelled: String(localized: "Conversion cancelled.")
        }
    }
}

/// Reports progress from 0 to 1. Called from any thread.
typealias FileConversionProgress = @Sendable (Double) -> Void

enum FileConverter {
    /// A new folder in the temporary directory, named like the other shelf temporaries (a UUID),
    /// so the shelf's orphan cleanup recognises it.
    static func makeOutputURL(fileName: String) throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(fileName)
    }

    // MARK: Video

    /// MP4/MOV re-encode, or M4A audio extraction, through an export session.
    static func export(
        _ source: URL,
        to target: FileConversionTarget,
        output: URL,
        progress: @escaping FileConversionProgress
    ) async throws {
        let asset = AVURLAsset(url: source)
        let preset: String
        let fileType: AVFileType
        switch target {
        case .mp4:
            preset = AVAssetExportPresetHighestQuality
            fileType = .mp4
        case .mov:
            preset = AVAssetExportPresetHighestQuality
            fileType = .mov
        case .m4a:
            preset = AVAssetExportPresetAppleM4A
            fileType = .m4a
        default:
            throw FileConversionError.exportUnavailable
        }
        let tracks = try await asset.loadTracks(withMediaType: target == .m4a ? .audio : .video)
        guard !tracks.isEmpty else {
            throw target == .m4a ? FileConversionError.noAudioTrack : FileConversionError.noVideoTrack
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset),
              session.supportedFileTypes.contains(fileType) else {
            throw FileConversionError.exportUnavailable
        }
        session.outputURL = output
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = fileType == .mp4

        let box = ExportSessionBox(session)
        let poll = Task {
            while !Task.isCancelled {
                progress(Double(box.session.progress))
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { poll.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                box.session.exportAsynchronously {
                    switch box.session.status {
                    case .completed:
                        continuation.resume()
                    case .cancelled:
                        continuation.resume(throwing: FileConversionError.cancelled)
                    default:
                        let reason = box.session.error?.localizedDescription ?? String(localized: "The export failed.")
                        continuation.resume(throwing: FileConversionError.failed(reason))
                    }
                }
            }
        } onCancel: {
            box.session.cancelExport()
        }
        progress(1)
    }

    // MARK: Uncompressed audio

    /// WAV or AIFF: decode the first audio track to 16-bit PCM and write it.
    static func writePCM(
        _ source: URL,
        to target: FileConversionTarget,
        output: URL,
        progress: @escaping FileConversionProgress
    ) async throws {
        let fileType: AVFileType
        let bigEndian: Bool
        switch target {
        case .wav: fileType = .wav; bigEndian = false
        case .aiff: fileType = .aiff; bigEndian = true
        default: throw FileConversionError.exportUnavailable
        }
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw FileConversionError.noAudioTrack
        }
        let duration = try await asset.load(.duration).seconds
        let descriptions = try await track.load(.formatDescriptions)
        let basic = descriptions.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let sampleRate = (basic?.mSampleRate).flatMap { $0 > 0 ? $0 : nil } ?? 44_100
        let channels = Int(min(2, max(1, basic?.mChannelsPerFrame ?? 2)))

        let pcm: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: bigEndian,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: pcm)
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else { throw FileConversionError.exportUnavailable }
        reader.add(readerOutput)

        let writer = try AVAssetWriter(outputURL: output, fileType: fileType)
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: pcm)
        writerInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(writerInput) else { throw FileConversionError.exportUnavailable }
        writer.add(writerInput)

        guard reader.startReading(), writer.startWriting() else {
            throw FileConversionError.failed(reader.error?.localizedDescription ?? writer.error?.localizedDescription ?? "")
        }
        writer.startSession(atSourceTime: .zero)

        let pump = PCMPump(reader: reader, output: readerOutput, writer: writer, input: writerInput)
        try await withTaskCancellationHandler {
            try await pump.run(duration: duration, progress: progress)
        } onCancel: {
            pump.cancel()
        }
        progress(1)
    }

    // MARK: GIF

    static func writeGIF(
        _ source: URL,
        output: URL,
        progress: @escaping FileConversionProgress
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw FileConversionError.noVideoTrack
        }
        let duration = try await asset.load(.duration).seconds
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let natural = naturalSize.applying(transform)
        let size = CGSize(width: abs(natural.width), height: abs(natural.height))
        guard let plan = GIFFramePlan.make(duration: duration, naturalSize: size) else {
            throw FileConversionError.noVideoTrack
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = plan.pixelSize
        let tolerance = CMTime(seconds: plan.frameDelay / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, UTType.gif.identifier as CFString, plan.frameCount, nil
        ) else {
            throw FileConversionError.exportUnavailable
        }
        let fileProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(destination, fileProperties)
        let frameProperties = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: plan.frameDelay,
                kCGImagePropertyGIFUnclampedDelayTime: plan.frameDelay,
            ],
        ] as CFDictionary

        for index in 0..<plan.frameCount {
            try Task.checkCancellation()
            let time = CMTime(seconds: plan.frameTime(at: index), preferredTimescale: 600)
            let image = try await generator.image(at: time).image
            CGImageDestinationAddImage(destination, image, frameProperties)
            progress(Double(index + 1) / Double(plan.frameCount) * 0.95)
        }
        guard CGImageDestinationFinalize(destination) else {
            throw FileConversionError.failed(String(localized: "Could not write the GIF."))
        }
        progress(1)
    }

    // MARK: Documents

    /// Plain text from a PDF, or from rich text, HTML and word-processor documents.
    static func writePlainText(_ source: URL, output: URL) async throws {
        let text: String
        if let type = try? source.resourceValues(forKeys: [.contentTypeKey]).contentType, type.conforms(to: .pdf) {
            guard let document = PDFDocument(url: source) else {
                throw FileConversionError.unreadable(source.lastPathComponent)
            }
            text = document.string ?? ""
        } else {
            text = try await attributedText(from: source).string
        }
        try Data(text.utf8).write(to: output, options: .atomic)
    }

    static func writePDF(fromText source: URL, output: URL) async throws {
        let attributed = try await attributedText(from: source)
        try TextPDFRenderer.render(attributed).write(to: output, options: .atomic)
    }

    /// NSAttributedString's HTML import uses WebKit and must run on the main thread.
    @MainActor
    static func attributedText(from source: URL) throws -> NSAttributedString {
        let type = try? source.resourceValues(forKeys: [.contentTypeKey]).contentType
        if let type, type.conforms(to: .plainText), !type.conforms(to: .html) {
            let string: String
            do {
                string = try String(contentsOf: source, encoding: .utf8)
            } catch {
                var encoding = String.Encoding.utf8
                string = try String(contentsOf: source, usedEncoding: &encoding)
            }
            return NSAttributedString(string: string, attributes: TextPDFRenderer.plainTextAttributes)
        }
        do {
            return try NSAttributedString(url: source, options: [:], documentAttributes: nil)
        } catch {
            throw FileConversionError.unreadable(source.lastPathComponent)
        }
    }
}

/// Lays text out on US Letter pages with Core Text.
enum TextPDFRenderer {
    static let pageSize = CGSize(width: 612, height: 792)
    static let margin: CGFloat = 54

    static var plainTextAttributes: [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.black,
        ]
    }

    static func render(_ text: NSAttributedString) throws -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw FileConversionError.failed(String(localized: "Could not create the PDF."))
        }
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let textRect = mediaBox.insetBy(dx: margin, dy: margin)
        var location = 0
        let length = text.length
        repeat {
            context.beginPDFPage(nil)
            let path = CGPath(rect: textRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
            CTFrameDraw(frame, context)
            let visible = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()
            // A frame that fits nothing (e.g. a single huge glyph) would loop forever.
            guard visible.length > 0 else { break }
            location += visible.length
        } while location < length
        context.closePDF()
        return data as Data
    }
}

/// AVAssetExportSession is not Sendable; it is only touched through this box.
private final class ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) { self.session = session }
}

/// Moves PCM buffers from the reader to the writer on the writer's request queue.
private final class PCMPump: @unchecked Sendable {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let queue = DispatchQueue(label: "notchyard.convert.pcm")
    private let lock = NSLock()
    private var cancelled = false

    init(reader: AVAssetReader, output: AVAssetReaderTrackOutput, writer: AVAssetWriter, input: AVAssetWriterInput) {
        self.reader = reader
        self.output = output
        self.writer = writer
        self.input = input
    }

    func cancel() {
        lock.withLock { cancelled = true }
    }

    private var isCancelled: Bool { lock.withLock { cancelled } }

    func run(duration: Double, progress: @escaping FileConversionProgress) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            input.requestMediaDataWhenReady(on: queue) { [self] in
                while input.isReadyForMoreMediaData {
                    if isCancelled {
                        reader.cancelReading()
                        input.markAsFinished()
                        writer.cancelWriting()
                        continuation.resume(throwing: FileConversionError.cancelled)
                        return
                    }
                    guard let buffer = output.copyNextSampleBuffer() else {
                        input.markAsFinished()
                        if reader.status == .failed {
                            writer.cancelWriting()
                            continuation.resume(throwing: FileConversionError.failed(reader.error?.localizedDescription ?? ""))
                            return
                        }
                        writer.finishWriting { [writer] in
                            if writer.status == .completed {
                                continuation.resume()
                            } else {
                                continuation.resume(throwing: FileConversionError.failed(writer.error?.localizedDescription ?? ""))
                            }
                        }
                        return
                    }
                    if duration > 0 {
                        let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                        progress(min(0.99, max(0, time / duration)))
                    }
                    if !input.append(buffer) {
                        reader.cancelReading()
                        writer.cancelWriting()
                        continuation.resume(throwing: FileConversionError.failed(writer.error?.localizedDescription ?? ""))
                        return
                    }
                }
            }
        }
    }
}
