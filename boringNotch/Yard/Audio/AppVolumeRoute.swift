//
//  AppVolumeRoute.swift
//  Notchyard
//
//  Reroutes one app's sound to set its volume: a process tap captures the app (and silences its
//  own output while the tap is being read), and a private aggregate device plays the captured
//  sound on the default output at the chosen gain. Destroying the route gives the app its own
//  output back. Taps and private aggregate devices belong to this process, so Core Audio also
//  removes them if Notchyard quits or crashes.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AudioToolbox
import CoreAudio
import Foundation

@available(macOS 14.2, *)
final class AppVolumeRoute {
    enum Failure: Error {
        case tap(OSStatus)
        case tapFormat
        case aggregate(OSStatus)
        case ioProc(OSStatus)
        case start(OSStatus)
    }

    let spec: AppVolumeRouteSpec
    let outputDevice: AudioObjectID

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private let state: UnsafeMutablePointer<AppVolumeRenderState>
    private let createdAt = Date()

    private static let alreadyGoneStatuses: Set<OSStatus> = [kAudioHardwareBadObjectError, kAudioHardwareUnknownPropertyError]

    init(spec: AppVolumeRouteSpec, outputDevice: AudioObjectID, outputDeviceUID: String) throws {
        self.spec = spec
        self.outputDevice = outputDevice
        state = .allocate(capacity: 1)
        state.initialize(to: AppVolumeRenderState(targetGain: spec.gain, currentGain: spec.gain, heardSignal: false))
        do {
            try build(outputDeviceUID: outputDeviceUID)
        } catch {
            tearDown()
            throw error
        }
    }

    deinit {
        tearDown()
    }

    var gain: Float {
        get { state.pointee.targetGain }
        set { state.pointee.targetGain = newValue }
    }

    var currentSpec: AppVolumeRouteSpec {
        AppVolumeRouteSpec(key: spec.key, processObjects: spec.processObjects, gain: gain)
    }

    var heardSignal: Bool { state.pointee.heardSignal }
    var age: TimeInterval { Date().timeIntervalSince(createdAt) }

    private func build(outputDeviceUID: String) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: spec.processObjects)
        description.name = "Notchyard app volume"
        description.isPrivate = true
        description.isExclusive = false
        // Silenced only while this route reads the tap: if the route stops for any reason the
        // app is heard again on its own.
        description.muteBehavior = .mutedWhenTapped

        var newTap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &newTap)
        guard tapStatus == noErr, newTap != kAudioObjectUnknown else { throw Failure.tap(tapStatus) }
        tapID = newTap

        guard let tapUID = CoreAudioProperty.string(tapID, kAudioTapPropertyUID),
              let format = CoreAudioProperty.tapFormat(tapID),
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else {
            throw Failure.tapFormat
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notchyard App Volume",
            kAudioAggregateDeviceUIDKey: "dev.lovinmaxwell.notchyard.appvolume.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceClockDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceIsStackedKey: 0,
            kAudioAggregateDeviceTapAutoStartKey: 1,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputDeviceUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: 1
                ]
            ]
        ]
        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate)
        guard aggregateStatus == noErr, newAggregate != kAudioObjectUnknown else { throw Failure.aggregate(aggregateStatus) }
        aggregateID = newAggregate

        // The block runs on Core Audio's real-time I/O thread (no dispatch queue) and touches
        // only the render state.
        let state = self.state
        var newProc: AudioDeviceIOProcID?
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(&newProc, aggregateID, nil) { _, inputData, _, outputData, _ in
            AppVolumeRenderer.render(
                input: UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData)),
                output: UnsafeMutableAudioBufferListPointer(outputData),
                state: state
            )
        }
        guard procStatus == noErr, let newProc else { throw Failure.ioProc(procStatus) }
        ioProcID = newProc

        // The aggregate's inputs are the output device's own inputs (a headset microphone, say)
        // followed by the tap. Skip the device's and switch them off for this I/O proc, so no
        // microphone is opened.
        let deviceInputs = CoreAudioProperty.objectList(outputDevice, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).count
        let aggregateInputs = CoreAudioProperty.objectList(aggregateID, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).count
        let skipped = min(deviceInputs, max(0, aggregateInputs - 1))
        state.pointee.skippedInputBuffers = skipped
        if skipped > 0 {
            switchOffInputStreams(first: skipped, of: aggregateInputs, ioProc: newProc)
        }

        let startStatus = AudioDeviceStart(aggregateID, newProc)
        guard startStatus == noErr else { throw Failure.start(startStatus) }
    }

    private func switchOffInputStreams(first count: Int, of total: Int, ioProc: AudioDeviceIOProcID) {
        // AudioHardwareIOProcStreamUsage: the I/O proc, a stream count, then one on/off flag per stream.
        let flagsOffset = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
        let size = flagsOffset + MemoryLayout<UInt32>.size * total
        let usage = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment)
        defer { usage.deallocate() }
        usage.storeBytes(of: unsafeBitCast(ioProc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        usage.storeBytes(of: UInt32(total), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        for index in 0..<total {
            usage.storeBytes(of: index < count ? 0 : 1, toByteOffset: flagsOffset + index * MemoryLayout<UInt32>.size, as: UInt32.self)
        }
        var address = CoreAudioProperty.address(kAudioDevicePropertyIOProcStreamUsage, scope: kAudioObjectPropertyScopeInput)
        let status = AudioObjectSetPropertyData(aggregateID, &address, 0, nil, UInt32(size), usage)
        if status != noErr {
            NSLog("[AppVolume] Switching off the output device's inputs failed: \(status)")
        }
    }

    /// Stops playback first, then removes the tap, which un-silences the app.
    private func tearDown() {
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            let status = AudioHardwareDestroyAggregateDevice(aggregateID)
            if status != noErr, !Self.alreadyGoneStatuses.contains(status) {
                NSLog("[AppVolume] Destroying the aggregate device failed: \(status)")
            }
            aggregateID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            let status = AudioHardwareDestroyProcessTap(tapID)
            if status != noErr, !Self.alreadyGoneStatuses.contains(status) {
                NSLog("[AppVolume] Destroying the process tap failed: \(status)")
            }
            tapID = kAudioObjectUnknown
        }
        if ioProcID == nil, aggregateID == kAudioObjectUnknown, !stateReleased {
            stateReleased = true
            state.deinitialize(count: 1)
            state.deallocate()
        }
    }

    private var stateReleased = false
}

/// Small typed reads of Core Audio properties.
enum CoreAudioProperty {
    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: CFString?
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        guard status == noErr, let value else { return nil }
        return value as String
    }

    static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func pid(_ object: AudioObjectID) -> pid_t? {
        var address = address(kAudioProcessPropertyPID)
        var size = UInt32(MemoryLayout<pid_t>.size)
        var value: pid_t = 0
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, value > 0 else { return nil }
        return value
    }

    static func objectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioObjectID>.size) else { return [] }
        var list = [AudioObjectID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        let status = list.withUnsafeMutableBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return kAudioHardwareBadPropertySizeError }
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, base)
        }
        guard status == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = address(kAudioTapPropertyFormat)
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var format = AudioStreamBasicDescription()
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr else { return nil }
        return format
    }

    static func defaultOutputDevice() -> AudioObjectID {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var device = AudioObjectID(kAudioObjectUnknown)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else {
            return kAudioObjectUnknown
        }
        return device
    }
}
