//
//  MP3Encoder.swift
//  Notchyard
//
//  MP3 output for the converter. AVFoundation decodes the sound track to
//  16-bit PCM and the bundled LAME library (Packages/LAME) encodes it.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

@preconcurrency import AVFoundation
import CLAME
import Foundation

/// Constant bitrates offered for MP3.
enum MP3Bitrate: Int, CaseIterable, Identifiable, Sendable {
    case kbps128 = 128
    case kbps192 = 192
    case kbps256 = 256
    case kbps320 = 320

    static let standard = MP3Bitrate.kbps192

    var id: Int { rawValue }
    var displayName: String { "\(rawValue) kbps" }
}

enum MP3Encoder {
    /// Sample rates MPEG audio can store; anything else is resampled to 44.1 kHz.
    static let supportedSampleRates: [Double] = [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]

    static func encodingSampleRate(for sourceRate: Double) -> Double {
        supportedSampleRates.contains(sourceRate) ? sourceRate : 44_100
    }

    /// Worst-case MP3 bytes for `frames` PCM frames, as lame.h documents it.
    static func outputBufferSize(forFrames frames: Int) -> Int {
        frames + frames / 4 + 7_200
    }

    static func encode(
        _ source: URL,
        output: URL,
        bitrate: MP3Bitrate,
        progress: @escaping FileConversionProgress
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw FileConversionError.noAudioTrack
        }
        let duration = try await asset.load(.duration).seconds
        let descriptions = try await track.load(.formatDescriptions)
        let basic = descriptions.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let sampleRate = encodingSampleRate(for: basic?.mSampleRate ?? 44_100)
        let channels = Int(min(2, max(1, basic?.mChannelsPerFrame ?? 2)))

        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else { throw FileConversionError.exportUnavailable }
        reader.add(readerOutput)

        guard let lame = lame_init() else {
            throw FileConversionError.failed(String(localized: "The MP3 encoder could not start."))
        }
        defer { lame_close(lame) }
        lame_set_in_samplerate(lame, Int32(sampleRate))
        lame_set_num_channels(lame, Int32(channels))
        lame_set_mode(lame, channels == 1 ? MONO : JOINT_STEREO)
        lame_set_VBR(lame, vbr_off)
        lame_set_brate(lame, Int32(bitrate.rawValue))
        lame_set_quality(lame, 2)
        lame_set_bWriteVbrTag(lame, 1)
        guard lame_init_params(lame) >= 0 else {
            throw FileConversionError.failed(String(localized: "The MP3 encoder rejected these settings."))
        }

        FileManager.default.createFile(atPath: output.path, contents: nil)
        let file = try FileHandle(forWritingTo: output)
        defer { try? file.close() }

        guard reader.startReading() else {
            throw FileConversionError.failed(reader.error?.localizedDescription ?? "")
        }
        var pcm: [Int16] = []
        var mp3: [UInt8] = []
        while let buffer = readerOutput.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw FileConversionError.cancelled
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let byteCount = CMBlockBufferGetDataLength(block)
            let frames = byteCount / (2 * channels)
            guard frames > 0 else { continue }
            pcm = [Int16](repeating: 0, count: frames * channels)
            let status = pcm.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: frames * channels * 2, destination: raw.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw FileConversionError.failed(String(localized: "Could not read the sound.")) }

            let capacity = outputBufferSize(forFrames: frames)
            if mp3.count < capacity { mp3 = [UInt8](repeating: 0, count: capacity) }
            let written: Int32 = pcm.withUnsafeMutableBufferPointer { samples in
                mp3.withUnsafeMutableBufferPointer { out in
                    if channels == 1 {
                        lame_encode_buffer(lame, samples.baseAddress, samples.baseAddress, Int32(frames), out.baseAddress, Int32(capacity))
                    } else {
                        lame_encode_buffer_interleaved(lame, samples.baseAddress, Int32(frames), out.baseAddress, Int32(capacity))
                    }
                }
            }
            guard written >= 0 else {
                throw FileConversionError.failed(String(localized: "MP3 encoding failed (\(written))."))
            }
            if written > 0 { try file.write(contentsOf: mp3[0..<Int(written)]) }
            if duration > 0 {
                let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                progress(min(0.99, max(0, time / duration)))
            }
        }
        if reader.status == .failed {
            throw FileConversionError.failed(reader.error?.localizedDescription ?? "")
        }

        var tail = [UInt8](repeating: 0, count: 7_200)
        let flushed = tail.withUnsafeMutableBufferPointer { lame_encode_flush(lame, $0.baseAddress, Int32($0.count)) }
        if flushed > 0 { try file.write(contentsOf: tail[0..<Int(flushed)]) }

        // The first frame was a placeholder; the LAME tag holds the length and gapless info.
        var tag = [UInt8](repeating: 0, count: 2_880)
        let tagSize = tag.withUnsafeMutableBufferPointer { lame_get_lametag_frame(lame, $0.baseAddress, $0.count) }
        if tagSize > 0, tagSize <= tag.count {
            try file.seek(toOffset: 0)
            try file.write(contentsOf: tag[0..<tagSize])
        }
        progress(1)
    }
}
