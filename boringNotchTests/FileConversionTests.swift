//
//  FileConversionTests.swift
//  boringNotchTests
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import AVFoundation
import CoreMedia
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import boringNotch

final class FileConversionTests: XCTestCase {
    private let allImageTypes: Set<String> = Set(FileConversionMatrix.imageTargets.map(\.utType.identifier))

    // MARK: Source kinds

    func testSourceKindsFollowTheFileType() {
        XCTAssertEqual(FileConversionSourceKind(type: .quickTimeMovie), .video)
        XCTAssertEqual(FileConversionSourceKind(type: .mpeg4Movie), .video)
        XCTAssertEqual(FileConversionSourceKind(type: .mp3), .audio)
        XCTAssertEqual(FileConversionSourceKind(type: .wav), .audio)
        XCTAssertEqual(FileConversionSourceKind(type: .png), .image)
        XCTAssertEqual(FileConversionSourceKind(type: .pdf), .pdf)
        XCTAssertEqual(FileConversionSourceKind(type: .rtf), .text)
        XCTAssertEqual(FileConversionSourceKind(type: .html), .text)
        XCTAssertEqual(FileConversionSourceKind(type: .plainText), .text)
        XCTAssertEqual(UTType("org.openxmlformats.wordprocessingml.document").flatMap(FileConversionSourceKind.init(type:)), .text)
        XCTAssertNil(FileConversionSourceKind(type: .zip))
        XCTAssertNil(FileConversionSourceKind(type: .folder))
    }

    // MARK: Matrix

    func testVideoOffersContainersGIFAndSoundButNotItsOwnFormat() {
        let fromMOV = FileConversionMatrix.targets(for: .video, sourceType: .quickTimeMovie, writableImageTypes: allImageTypes)
        XCTAssertEqual(fromMOV, [.mp4, .gif, .m4a, .wav, .aiff, .mp3])
        let fromMP4 = FileConversionMatrix.targets(for: .video, sourceType: .mpeg4Movie, writableImageTypes: allImageTypes)
        XCTAssertEqual(fromMP4, [.mov, .gif, .m4a, .wav, .aiff, .mp3])
    }

    func testAudioOffersOnlyOtherAudioFormats() {
        XCTAssertEqual(FileConversionMatrix.targets(for: .audio, sourceType: .mp3, writableImageTypes: allImageTypes), [.m4a, .wav, .aiff])
        XCTAssertEqual(FileConversionMatrix.targets(for: .audio, sourceType: .wav, writableImageTypes: allImageTypes), [.m4a, .aiff, .mp3])
        let m4a = UTType("com.apple.m4a-audio")!
        XCTAssertEqual(FileConversionMatrix.targets(for: .audio, sourceType: m4a, writableImageTypes: allImageTypes), [.wav, .aiff, .mp3])
        XCTAssertEqual(FileConversionMatrix.targets(for: .audio, sourceType: .aiff, writableImageTypes: allImageTypes), [.m4a, .wav, .mp3])
    }

    func testImagesOfferOnlyFormatsThisMacCanWritePlusPDF() {
        let writable: Set<String> = [UTType.png.identifier, UTType.jpeg.identifier]
        XCTAssertEqual(FileConversionMatrix.targets(for: .image, sourceType: .png, writableImageTypes: writable), [.jpeg, .pdf])
        XCTAssertEqual(FileConversionMatrix.targets(for: .image, sourceType: .heic, writableImageTypes: writable), [.png, .jpeg, .pdf])
    }

    func testDocumentsConvertToTextAndPDF() {
        XCTAssertEqual(FileConversionMatrix.targets(for: .pdf, sourceType: .pdf, writableImageTypes: allImageTypes), [.txt])
        XCTAssertEqual(FileConversionMatrix.targets(for: .text, sourceType: .rtf, writableImageTypes: allImageTypes), [.txt, .pdf])
        XCTAssertEqual(FileConversionMatrix.targets(for: .text, sourceType: .plainText, writableImageTypes: allImageTypes), [.pdf])
    }

    func testMixedDropsOfferOnlyWhatEveryFileSupports() {
        XCTAssertEqual(FileConversionMatrix.commonTargets(for: [.quickTimeMovie, .mp3], writableImageTypes: allImageTypes), [.m4a, .wav, .aiff])
        XCTAssertEqual(FileConversionMatrix.commonTargets(for: [.quickTimeMovie, .wav], writableImageTypes: allImageTypes), [.m4a, .aiff, .mp3])
        XCTAssertEqual(FileConversionMatrix.commonTargets(for: [.png, .rtf], writableImageTypes: allImageTypes), [.pdf])
        XCTAssertEqual(FileConversionMatrix.commonTargets(for: [.png, .zip], writableImageTypes: allImageTypes), [])
        XCTAssertEqual(FileConversionMatrix.commonTargets(for: [], writableImageTypes: allImageTypes), [])
    }

    func testSeveralImagesBecomeOnePDF() {
        XCTAssertTrue(FileConversionMatrix.combinesIntoOneFile(target: .pdf, kinds: [.image, .image]))
        XCTAssertFalse(FileConversionMatrix.combinesIntoOneFile(target: .pdf, kinds: [.image]))
        XCTAssertFalse(FileConversionMatrix.combinesIntoOneFile(target: .pdf, kinds: [.image, .text]))
        XCTAssertFalse(FileConversionMatrix.combinesIntoOneFile(target: .png, kinds: [.image, .image]))
    }

    func testOutputKeepsTheSourceName() {
        let source = URL(fileURLWithPath: "/tmp/Holiday clip.final.mov")
        XCTAssertEqual(FileConversionMatrix.outputFileName(for: source, target: .mp4), "Holiday clip.final.mp4")
        XCTAssertEqual(FileConversionMatrix.outputFileName(for: source, target: .jpeg), "Holiday clip.final.jpg")
    }

    // MARK: GIF plan

    func testShortClipKeepsTwelveFramesASecond() throws {
        let plan = try XCTUnwrap(GIFFramePlan.make(duration: 5, naturalSize: CGSize(width: 1920, height: 1080)))
        XCTAssertEqual(plan.frameDelay, 0.08, accuracy: 0.0001)
        XCTAssertEqual(plan.frameCount, 62)
        XCTAssertEqual(plan.pixelSize, CGSize(width: 480, height: 270))
        XCTAssertEqual(plan.coveredDuration, 5, accuracy: 0.0001)
    }

    func testLongerClipLowersTheRateToStayInTheFrameBudget() throws {
        let plan = try XCTUnwrap(GIFFramePlan.make(duration: 40, naturalSize: CGSize(width: 640, height: 480)))
        XCTAssertEqual(plan.frameDelay, 0.17, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(plan.frameCount, GIFFramePlan.maximumFrames)
        XCTAssertEqual(plan.coveredDuration, 40, accuracy: 0.0001)
    }

    func testVeryLongClipUsesOnlyItsStartAtTheSlowestRate() throws {
        let plan = try XCTUnwrap(GIFFramePlan.make(duration: 600, naturalSize: CGSize(width: 1080, height: 1920)))
        XCTAssertEqual(plan.frameDelay, 0.2, accuracy: 0.0001)
        XCTAssertEqual(plan.frameCount, GIFFramePlan.maximumFrames)
        XCTAssertEqual(plan.coveredDuration, 48, accuracy: 0.0001)
        XCTAssertEqual(plan.pixelSize, CGSize(width: 270, height: 480))
        XCTAssertEqual(plan.frameTime(at: 10), 2, accuracy: 0.0001)
    }

    func testSmallVideoIsNotUpscaledAndBadInputHasNoPlan() throws {
        let plan = try XCTUnwrap(GIFFramePlan.make(duration: 1, naturalSize: CGSize(width: 321, height: 99)))
        XCTAssertEqual(plan.pixelSize, CGSize(width: 322, height: 100))
        XCTAssertNil(GIFFramePlan.make(duration: 0, naturalSize: CGSize(width: 10, height: 10)))
        XCTAssertNil(GIFFramePlan.make(duration: .nan, naturalSize: CGSize(width: 10, height: 10)))
        XCTAssertNil(GIFFramePlan.make(duration: 3, naturalSize: .zero))
    }

    func testPercentTextRoundsDown() {
        XCTAssertEqual(fileActivityPercentText(0.999), "99%")
        XCTAssertEqual(fileActivityPercentText(1.4), "100%")
        XCTAssertEqual(fileActivityPercentText(nil), "")
    }

    // MARK: Real conversions (generated input, no network)

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("convert-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func makeTone(seconds: Double = 0.5) throws -> URL {
        let url = scratch.appendingPathComponent("tone.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ])
        let frames = AVAudioFrameCount(44_100 * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<Int(frames) {
            samples[index] = Float(sin(Double(index) * 2 * .pi * 440 / 44_100) * 0.5)
        }
        try file.write(from: buffer)
        return url
    }

    private func duration(of url: URL) async throws -> Double {
        try await AVURLAsset(url: url).load(.duration).seconds
    }

    func testWAVBecomesAIFFAndM4AOfTheSameLength() async throws {
        let tone = try makeTone()
        let progress = ProgressRecorder()
        let outputs = try await FileConversionCenter.run([tone], to: .aiff) { progress.add($0) }
        let aiff = try XCTUnwrap(outputs.first)
        defer { try? FileManager.default.removeItem(at: aiff.deletingLastPathComponent()) }
        XCTAssertEqual(aiff.pathExtension, "aiff")
        let aiffDuration = try await duration(of: aiff)
        XCTAssertEqual(aiffDuration, 0.5, accuracy: 0.02)
        XCTAssertEqual(progress.values.last, 1)
        XCTAssertEqual(progress.values, progress.values.sorted(), "progress never goes backwards")

        let m4aOutputs = try await FileConversionCenter.run([tone], to: .m4a) { _ in }
        let m4a = try XCTUnwrap(m4aOutputs.first)
        defer { try? FileManager.default.removeItem(at: m4a.deletingLastPathComponent()) }
        XCTAssertEqual(m4a.pathExtension, "m4a")
        let m4aDuration = try await duration(of: m4a)
        XCTAssertEqual(m4aDuration, 0.5, accuracy: 0.1)
    }

    func testToneEncodedToMP3DecodesBackToTheSameTone() async throws {
        let tone = try makeTone(seconds: 1)
        let outputs = try await FileConversionCenter.run([tone], to: .mp3, mp3Bitrate: .kbps128) { _ in }
        let mp3 = try XCTUnwrap(outputs.first)
        defer { try? FileManager.default.removeItem(at: mp3.deletingLastPathComponent()) }
        XCTAssertEqual(mp3.pathExtension, "mp3")
        let header = try FileHandle(forReadingFrom: mp3).read(upToCount: 2) ?? Data()
        XCTAssertEqual(header.first, 0xFF, "starts with an MPEG frame sync")

        let asset = AVURLAsset(url: mp3)
        let track = try await asset.loadTracks(withMediaType: .audio).first
        let format = try await XCTUnwrap(track).load(.formatDescriptions).first
        XCTAssertEqual(format.map(CMFormatDescriptionGetMediaSubType), kAudioFormatMPEGLayer3)
        let seconds = try await asset.load(.duration).seconds
        XCTAssertEqual(seconds, 1, accuracy: 0.1)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(track), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples: [Int16] = []
        while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            var chunk = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
            _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            samples += chunk
        }
        XCTAssertGreaterThan(samples.count, 40_000)
        // Middle half only, away from encoder delay and padding.
        let middle = samples[(samples.count / 4)..<(samples.count * 3 / 4)]
        var crossings = 0
        var previous = middle.first ?? 0
        for sample in middle.dropFirst() {
            if (previous < 0) != (sample < 0) { crossings += 1 }
            previous = sample
        }
        let seconds2 = Double(middle.count) / 44_100
        let frequency = Double(crossings) / 2 / seconds2
        XCTAssertEqual(frequency, 440, accuracy: 15, "decoded pitch matches the 440 Hz input")
        let peak = middle.map { abs(Int($0)) }.max() ?? 0
        XCTAssertGreaterThan(peak, 10_000, "the tone survives at about its original level (0.5 of full scale)")
    }

    func testMP3RatesAndBufferSizing() {
        XCTAssertEqual(MP3Encoder.encodingSampleRate(for: 48_000), 48_000)
        XCTAssertEqual(MP3Encoder.encodingSampleRate(for: 96_000), 44_100)
        XCTAssertEqual(MP3Encoder.outputBufferSize(forFrames: 1_152), 1_152 + 288 + 7_200)
        XCTAssertEqual(MP3Bitrate.allCases.map(\.rawValue), [128, 192, 256, 320])
    }

    func testAudioWithoutVideoCannotBecomeAGIF() async {
        do {
            let tone = try makeTone(seconds: 0.1)
            _ = try await FileConversionCenter.run([tone], to: .gif) { _ in }
            XCTFail("expected an error")
        } catch {
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
    }

    func testRichTextBecomesPlainTextAndAPagedPDF() async throws {
        let rtf = scratch.appendingPathComponent("notes.rtf")
        let body = String(repeating: "A line of notes for the converter test.\n", count: 200)
        let attributed = NSAttributedString(string: body, attributes: [.font: NSFont.systemFont(ofSize: 14)])
        let data = try attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        try data.write(to: rtf)

        let txtOutputs = try await FileConversionCenter.run([rtf], to: .txt) { _ in }
        let txt = try XCTUnwrap(txtOutputs.first)
        defer { try? FileManager.default.removeItem(at: txt.deletingLastPathComponent()) }
        XCTAssertEqual(try String(contentsOf: txt, encoding: .utf8), body)

        let pdfOutputs = try await FileConversionCenter.run([rtf], to: .pdf) { _ in }
        let pdf = try XCTUnwrap(pdfOutputs.first)
        defer { try? FileManager.default.removeItem(at: pdf.deletingLastPathComponent()) }
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        XCTAssertGreaterThan(document.pageCount, 1, "200 lines do not fit one page")
        XCTAssertTrue(document.string?.contains("A line of notes") == true)
    }

    func testEmptyTextStillRendersOnePage() throws {
        let data = try TextPDFRenderer.render(NSAttributedString(string: ""))
        XCTAssertEqual(PDFDocument(data: data)?.pageCount, 1)
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    func add(_ value: Double) { lock.withLock { stored.append(value) } }
    var values: [Double] { lock.withLock { stored } }
}
