//
//  FileConversion.swift
//  Notchyard
//
//  What a dropped file can be converted to. Pure rules, no I/O, so the
//  format matrix and the GIF frame plan are testable.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// The kinds of file the converter understands.
enum FileConversionSourceKind: Equatable, Sendable {
    case video
    case audio
    case image
    case pdf
    case text

    private static let wordDocument = UTType("org.openxmlformats.wordprocessingml.document")
    private static let legacyWordDocument = UTType("com.microsoft.word.doc")
    private static let openDocumentText = UTType("org.oasis-open.opendocument.text")

    /// Nil when the type is not something the converter reads.
    init?(type: UTType) {
        if type.conforms(to: .movie) {
            self = .video
        } else if type.conforms(to: .audio) {
            self = .audio
        } else if type.conforms(to: .pdf) {
            self = .pdf
        } else if type.conforms(to: .image) {
            self = .image
        } else if type.conforms(to: .plainText)
                    || type.conforms(to: .rtf)
                    || type.conforms(to: .rtfd)
                    || type.conforms(to: .flatRTFD)
                    || type.conforms(to: .html)
                    || [Self.wordDocument, Self.legacyWordDocument, Self.openDocumentText]
                        .contains(where: { $0.map(type.conforms(to:)) ?? false }) {
            self = .text
        } else {
            return nil
        }
    }
}

/// One output format. Image formats map onto the formats ImageProcessingService writes.
enum FileConversionTarget: String, CaseIterable, Identifiable, Sendable {
    case mp4, mov, gif
    case m4a, wav, aiff, mp3
    case png, jpeg, heic, tiff, webp, bmp
    case pdf, txt

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mp4: "MP4"
        case .mov: "MOV"
        case .gif: "GIF"
        case .m4a: "M4A"
        case .wav: "WAV"
        case .aiff: "AIFF"
        case .mp3: "MP3"
        case .png: "PNG"
        case .jpeg: "JPG"
        case .heic: "HEIC"
        case .tiff: "TIFF"
        case .webp: "WEBP"
        case .bmp: "BMP"
        case .pdf: "PDF"
        case .txt: "TXT"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        default: rawValue
        }
    }

    /// The type a file of this format has, used to skip "convert to what it already is".
    var utType: UTType {
        switch self {
        case .mp4: .mpeg4Movie
        case .mov: .quickTimeMovie
        case .gif: .gif
        case .m4a: .mpeg4Audio
        case .wav: .wav
        case .aiff: .aiff
        case .mp3: .mp3
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .tiff: .tiff
        case .webp: UTType("org.webmproject.webp") ?? UTType(importedAs: "org.webmproject.webp")
        case .bmp: .bmp
        case .pdf: .pdf
        case .txt: .plainText
        }
    }

    var isImageFormat: Bool {
        switch self {
        case .png, .jpeg, .heic, .tiff, .webp, .bmp: true
        default: false
        }
    }

    /// Menu grouping.
    var group: Group {
        switch self {
        case .mp4, .mov, .gif: .video
        case .m4a, .wav, .aiff, .mp3: .audio
        case .png, .jpeg, .heic, .tiff, .webp, .bmp: .image
        case .pdf, .txt: .document
        }
    }

    enum Group: CaseIterable {
        case video, audio, image, document
    }
}

enum FileConversionMatrix {
    static let imageTargets: [FileConversionTarget] = [.png, .jpeg, .heic, .tiff, .webp, .bmp]

    /// Targets for one file. `writableImageTypes` are the UTType identifiers ImageIO can write on this Mac.
    static func targets(
        for kind: FileConversionSourceKind,
        sourceType: UTType,
        writableImageTypes: Set<String>
    ) -> [FileConversionTarget] {
        let candidates: [FileConversionTarget]
        switch kind {
        case .video:
            candidates = [.mp4, .mov, .gif, .m4a, .wav, .aiff, .mp3]
        case .audio:
            candidates = [.m4a, .wav, .aiff, .mp3]
        case .image:
            candidates = imageTargets.filter { writableImageTypes.contains($0.utType.identifier) } + [.pdf]
        case .pdf:
            candidates = [.txt]
        case .text:
            candidates = [.txt, .pdf]
        }
        return candidates.filter { !isSameFormat($0, as: sourceType) }
    }

    /// Targets every dropped file supports, in menu order. Empty when any file is unsupported.
    static func commonTargets(
        for types: [UTType],
        writableImageTypes: Set<String>
    ) -> [FileConversionTarget] {
        guard !types.isEmpty else { return [] }
        var common: [FileConversionTarget]?
        for type in types {
            guard let kind = FileConversionSourceKind(type: type) else { return [] }
            let targets = Self.targets(for: kind, sourceType: type, writableImageTypes: writableImageTypes)
            common = common.map { current in current.filter(targets.contains) } ?? targets
        }
        return common ?? []
    }

    /// Several images converted to PDF become one document; everything else is one output per file.
    static func combinesIntoOneFile(target: FileConversionTarget, kinds: [FileConversionSourceKind]) -> Bool {
        target == .pdf && kinds.count > 1 && kinds.allSatisfy { $0 == .image }
    }

    private static func isSameFormat(_ target: FileConversionTarget, as sourceType: UTType) -> Bool {
        switch target {
        case .txt:
            // Rich text and HTML conform to public.text but not to public.plain-text.
            return sourceType.conforms(to: .plainText)
        case .aiff:
            return sourceType.conforms(to: .aiff) || sourceType.identifier == "public.aifc-audio"
        default:
            return sourceType.conforms(to: target.utType)
        }
    }

    /// `name.ext` for the output. The base keeps the source name so the result is recognisable.
    static func outputFileName(for source: URL, target: FileConversionTarget) -> String {
        let base = source.deletingPathExtension().lastPathComponent
        return "\(base.isEmpty ? "Converted" : base).\(target.fileExtension)"
    }
}

/// How a clip becomes an animated GIF: how many frames, how far apart and how big.
struct GIFFramePlan: Equatable {
    let frameCount: Int
    /// Seconds between frames, in the 1/100 s steps GIF stores.
    let frameDelay: Double
    let pixelSize: CGSize
    /// How much of the clip the GIF covers (from the start).
    let coveredDuration: Double

    static let preferredFramesPerSecond = 12.0
    static let minimumFramesPerSecond = 5.0
    static let maximumFrames = 240
    static let maximumDimension: CGFloat = 480

    /// Short clips keep 12 fps; longer ones lower the rate to fit the frame budget,
    /// and past the slowest rate only the start of the clip is used.
    static func make(duration: Double, naturalSize: CGSize) -> GIFFramePlan? {
        guard duration.isFinite, duration > 0, naturalSize.width > 0, naturalSize.height > 0 else { return nil }
        let budgetRate = Double(maximumFrames) / duration
        let fps = max(minimumFramesPerSecond, min(preferredFramesPerSecond, budgetRate))
        let delay = max(0.02, (100 / fps).rounded() / 100)
        let covered = min(duration, Double(maximumFrames) * delay)
        // The epsilon keeps 48 / 0.2 from flooring to 239.
        let frames = max(1, min(maximumFrames, Int((covered / delay + 1e-9).rounded(.down))))

        let longest = max(naturalSize.width, naturalSize.height)
        let scale = min(1, maximumDimension / longest)
        // Even sizes keep scaled frames from blurring by half a pixel.
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * scale / 2).rounded() * 2) }
        return GIFFramePlan(
            frameCount: frames,
            frameDelay: delay,
            pixelSize: CGSize(width: even(naturalSize.width), height: even(naturalSize.height)),
            coveredDuration: covered
        )
    }

    /// Time of each frame in the source clip.
    func frameTime(at index: Int) -> Double {
        Double(index) * frameDelay
    }
}
