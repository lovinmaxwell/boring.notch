//
//  AppVolumeRenderer.swift
//  Notchyard
//
//  The real-time part of per-app volume: copies an app's captured sound to the output at the
//  chosen gain. Runs on Core Audio's I/O thread, so it never allocates or locks.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Accelerate
import CoreAudio
import Foundation

/// Shared between the main side (which sets `targetGain`) and the I/O thread. Lives in manually
/// allocated memory so the I/O thread reads plain aligned 32-bit values.
struct AppVolumeRenderState {
    /// The gain to reach, written by the main side.
    var targetGain: Float
    /// The gain the last buffer ended at, owned by the I/O thread.
    var currentGain: Float
    /// Set by the I/O thread once any captured sample was not silent.
    var heardSignal: Bool
    /// Input buffers that belong to the output device itself (its microphones, if any); the
    /// tap's buffers follow them and are the only ones read.
    var skippedInputBuffers: Int = 0
}

enum AppVolumeRenderer {
    /// Below this the input counts as silence (about -100 dBFS).
    static let silenceThreshold: Float = 1e-5

    static func channelCount(_ list: UnsafeMutableAudioBufferListPointer, from firstBuffer: Int = 0) -> Int {
        var total = 0
        for index in firstBuffer..<max(firstBuffer, list.count) { total += Int(list[index].mNumberChannels) }
        return total
    }

    /// Fills every output channel. Input channel n goes to output channel n; a mono input goes to
    /// the first two output channels; output channels without a source get silence. The gain
    /// moves from the previous buffer's gain to the target across this buffer.
    static func render(
        input: UnsafeMutableAudioBufferListPointer,
        output: UnsafeMutableAudioBufferListPointer,
        state: UnsafeMutablePointer<AppVolumeRenderState>
    ) {
        let firstInput = max(0, state.pointee.skippedInputBuffers)
        let inputChannels = channelCount(input, from: firstInput)
        let startGain = state.pointee.currentGain
        let endGain = state.pointee.targetGain
        var outputChannel = 0
        for outputBuffer in output {
            let channels = Int(outputBuffer.mNumberChannels)
            guard channels > 0, let outData = outputBuffer.mData else {
                outputChannel += channels
                continue
            }
            let outSamples = outData.assumingMemoryBound(to: Float.self)
            let frames = Int(outputBuffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            for channel in 0..<channels {
                let destination = outSamples.advanced(by: channel)
                let sourceChannel = inputChannels == 1 && outputChannel < 2 ? 0 : outputChannel
                var copied = 0
                if sourceChannel < inputChannels,
                   let source = locate(channel: sourceChannel, in: input, from: firstInput) {
                    copied = min(frames, source.frames)
                    if copied > 0 {
                        applyGain(
                            from: source.pointer, stride: source.stride,
                            to: destination, stride: channels,
                            frames: copied, startGain: startGain, endGain: endGain
                        )
                    }
                }
                if copied < frames {
                    vDSP_vclr(destination.advanced(by: copied * channels), vDSP_Stride(channels), vDSP_Length(frames - copied))
                }
                outputChannel += 1
            }
        }
        state.pointee.currentGain = endGain
        if !state.pointee.heardSignal, peak(of: input, from: firstInput) > silenceThreshold {
            state.pointee.heardSignal = true
        }
    }

    private static func locate(
        channel: Int,
        in list: UnsafeMutableAudioBufferListPointer,
        from firstBuffer: Int
    ) -> (pointer: UnsafePointer<Float>, stride: Int, frames: Int)? {
        var first = 0
        for index in firstBuffer..<max(firstBuffer, list.count) {
            let buffer = list[index]
            let channels = Int(buffer.mNumberChannels)
            if channel < first + channels {
                guard let data = buffer.mData else { return nil }
                let samples = UnsafePointer(data.assumingMemoryBound(to: Float.self))
                let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
                return (samples.advanced(by: channel - first), channels, frames)
            }
            first += channels
        }
        return nil
    }

    private static func applyGain(
        from source: UnsafePointer<Float>, stride sourceStride: Int,
        to destination: UnsafeMutablePointer<Float>, stride destinationStride: Int,
        frames: Int, startGain: Float, endGain: Float
    ) {
        if startGain == endGain {
            var gain = endGain
            vDSP_vsmul(source, vDSP_Stride(sourceStride), &gain, destination, vDSP_Stride(destinationStride), vDSP_Length(frames))
        } else {
            var gain = startGain
            var step = (endGain - startGain) / Float(frames)
            vDSP_vrampmul(source, vDSP_Stride(sourceStride), &gain, &step, destination, vDSP_Stride(destinationStride), vDSP_Length(frames))
        }
    }

    private static func peak(of list: UnsafeMutableAudioBufferListPointer, from firstBuffer: Int) -> Float {
        var result: Float = 0
        for index in firstBuffer..<max(firstBuffer, list.count) {
            let buffer = list[index]
            guard let data = buffer.mData else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            var bufferPeak: Float = 0
            vDSP_maxmgv(data.assumingMemoryBound(to: Float.self), 1, &bufferPeak, vDSP_Length(count))
            result = max(result, bufferPeak)
        }
        return result
    }
}
