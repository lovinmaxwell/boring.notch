//
//  AppVolumeMixerTests.swift
//  boringNotchTests
//

import CoreAudio
import XCTest
@testable import boringNotch

final class AppVolumeMixerTests: XCTestCase {
    // MARK: Gain mapping

    func testGainEndpointsAndCurve() {
        XCTAssertEqual(AppVolumeGain.amplitude(for: AppVolumeSetting(level: 1, isMuted: false)), 1)
        XCTAssertEqual(AppVolumeGain.amplitude(for: AppVolumeSetting(level: 0, isMuted: false)), 0)
        XCTAssertEqual(AppVolumeGain.amplitude(for: AppVolumeSetting(level: 0.5, isMuted: false)), 0.25, accuracy: 1e-6)
        XCTAssertEqual(AppVolumeGain.amplitude(for: AppVolumeSetting(level: 0.8, isMuted: true)), 0)
    }

    func testGainIsMonotonic() {
        var previous: Float = -1
        for step in 0...100 {
            let gain = AppVolumeGain.amplitude(for: AppVolumeSetting(level: Double(step) / 100, isMuted: false))
            XCTAssertGreaterThanOrEqual(gain, previous)
            previous = gain
        }
    }

    func testLevelClampsAndSnapsToFull() {
        XCTAssertEqual(AppVolumeGain.clampedLevel(1.4), 1)
        XCTAssertEqual(AppVolumeGain.clampedLevel(-0.2), 0)
        XCTAssertEqual(AppVolumeGain.clampedLevel(0.985), 1)
        XCTAssertEqual(AppVolumeGain.clampedLevel(.nan), 1)
        XCTAssertEqual(AppVolumeGain.clampedLevel(0.4), 0.4)
    }

    // MARK: Settings

    func testReturningToFullRemovesTheSetting() {
        var settings = AppVolumeMixerModel.updating([:], key: "a", level: 0.3)
        XCTAssertEqual(settings["a"], AppVolumeSetting(level: 0.3, isMuted: false))
        settings = AppVolumeMixerModel.updating(settings, key: "a", level: 0.99)
        XCTAssertNil(settings["a"])
    }

    func testMuteAtFullLevelKeepsTheSettingUntilUnmuted() {
        var settings = AppVolumeMixerModel.updating([:], key: "a", isMuted: true)
        XCTAssertEqual(settings["a"], AppVolumeSetting(level: 1, isMuted: true))
        settings = AppVolumeMixerModel.updating(settings, key: "a", isMuted: false)
        XCTAssertTrue(settings.isEmpty)
    }

    func testPruningDropsAppsThatQuit() {
        let settings = ["a": AppVolumeSetting(level: 0.5, isMuted: false), "gone": AppVolumeSetting(level: 0.2, isMuted: false)]
        let pruned = AppVolumeMixerModel.prunedSettings(settings, liveSources: [source("a", objects: [10])])
        XCTAssertEqual(Array(pruned.keys), ["a"])
    }

    // MARK: Route plans

    func testNewSettingStartsARoute() {
        let sources = [source("a", objects: [11, 10])]
        let desired = AppVolumeMixerModel.desiredRoutes(sources: sources, settings: ["a": AppVolumeSetting(level: 0.5, isMuted: false)])
        let plan = AppVolumeMixerModel.plan(active: [:], desired: desired)
        XCTAssertEqual(plan.start, [AppVolumeRouteSpec(key: "a", processObjects: [10, 11], gain: 0.25)])
        XCTAssertTrue(plan.stop.isEmpty)
    }

    func testBackToFullStopsTheRoute() {
        let active = ["a": AppVolumeRouteSpec(key: "a", processObjects: [10], gain: 0.25)]
        let settings = AppVolumeMixerModel.updating(["a": AppVolumeSetting(level: 0.5, isMuted: false)], key: "a", level: 1)
        let desired = AppVolumeMixerModel.desiredRoutes(sources: [source("a", objects: [10])], settings: settings)
        let plan = AppVolumeMixerModel.plan(active: active, desired: desired)
        XCTAssertEqual(plan.stop, ["a"])
        XCTAssertTrue(plan.start.isEmpty)
    }

    func testAppQuittingStopsTheRoute() {
        let active = ["a": AppVolumeRouteSpec(key: "a", processObjects: [10], gain: 0.25)]
        let settings = AppVolumeMixerModel.prunedSettings(["a": AppVolumeSetting(level: 0.5, isMuted: false)], liveSources: [])
        let desired = AppVolumeMixerModel.desiredRoutes(sources: [], settings: settings)
        XCTAssertEqual(AppVolumeMixerModel.plan(active: active, desired: desired).stop, ["a"])
    }

    func testGainChangeKeepsTheRoute() {
        let active = ["a": AppVolumeRouteSpec(key: "a", processObjects: [10], gain: 0.25)]
        let desired = ["a": AppVolumeRouteSpec(key: "a", processObjects: [10], gain: 0.04)]
        let plan = AppVolumeMixerModel.plan(active: active, desired: desired)
        XCTAssertEqual(plan.regain, [desired["a"]!])
        XCTAssertTrue(plan.stop.isEmpty)
        XCTAssertTrue(plan.start.isEmpty)
    }

    func testNewHelperProcessRebuildsTheRoute() {
        let active = ["a": AppVolumeRouteSpec(key: "a", processObjects: [10], gain: 0.25)]
        let desired = ["a": AppVolumeRouteSpec(key: "a", processObjects: [10, 12], gain: 0.25)]
        let plan = AppVolumeMixerModel.plan(active: active, desired: desired)
        XCTAssertEqual(plan.stop, ["a"])
        XCTAssertEqual(plan.start, [desired["a"]!])
    }

    func testUnchangedRoutesPlanNothing() {
        let routes = ["a": AppVolumeRouteSpec(key: "a", processObjects: [10], gain: 0.25)]
        XCTAssertTrue(AppVolumeMixerModel.plan(active: routes, desired: routes).isEmpty)
    }

    func testAppOnAnotherOutputIsNeverRerouted() {
        let sources = [source("a", objects: [10], otherOutput: true)]
        let desired = AppVolumeMixerModel.desiredRoutes(sources: sources, settings: ["a": AppVolumeSetting(level: 0.2, isMuted: false)])
        XCTAssertTrue(desired.isEmpty)
    }

    func testRowsShowPlayingAppsAndPausedAppsWithALevel() {
        let sources = [
            source("b", name: "Bravo", objects: [2]),
            source("a", name: "alpha", objects: [1]),
            source("idle", name: "Idle", objects: [3], playing: false),
            source("held", name: "Held", objects: [4], playing: false)
        ]
        let rows = AppVolumeMixerModel.rows(sources: sources, settings: ["held": AppVolumeSetting(level: 0.4, isMuted: false)])
        XCTAssertEqual(rows.map(\.id), ["a", "b", "held"])
        XCTAssertEqual(rows.last?.setting.level, 0.4)
        XCTAssertEqual(rows.first?.setting, .passthrough)
    }

    // MARK: Grouping

    func testHelpersGroupIntoTheirApp() {
        let processes = [
            process(10, pid: 100, playing: false),
            process(11, pid: 101, playing: true, devices: [5]),
            process(12, pid: 200, playing: true, devices: [5]),
            process(13, pid: 300, playing: true)
        ]
        let owners: [pid_t: AppAudioGrouping.Owner] = [
            100: .init(key: "com.browser", name: "Browser", iconPath: "/Applications/Browser.app"),
            101: .init(key: "com.browser", name: "Browser", iconPath: "/Applications/Browser.app"),
            200: .init(key: "com.player", name: "Player", iconPath: nil)
        ]
        let sources = AppAudioGrouping.sources(from: processes, defaultOutput: 5) { owners[$0.pid] }
        XCTAssertEqual(sources.map(\.id), ["com.browser", "com.player"])
        XCTAssertEqual(sources[0].processObjects, [10, 11])
        XCTAssertTrue(sources[0].isPlaying)
        XCTAssertFalse(sources[0].usesOtherOutput)
    }

    func testAppPlayingOnAnotherDeviceIsMarked() {
        let processes = [process(10, pid: 1, playing: true, devices: [9])]
        let sources = AppAudioGrouping.sources(from: processes, defaultOutput: 5) { _ in
            .init(key: "x", name: "X", iconPath: nil)
        }
        XCTAssertTrue(sources[0].usesOtherOutput)
    }

    func testOutermostAppBundle() {
        XCTAssertEqual(
            AppAudioGrouping.outermostAppBundlePath(containing: "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"),
            "/Applications/Browser.app"
        )
        XCTAssertNil(AppAudioGrouping.outermostAppBundlePath(containing: "/usr/libexec/daemon"))
        XCTAssertTrue(AppAudioGrouping.isSharedWebContent(bundleIdentifier: "com.apple.WebKit.GPU"))
        XCTAssertFalse(AppAudioGrouping.isSharedWebContent(bundleIdentifier: "com.apple.Safari"))
    }

    // MARK: Helpers

    private func source(_ id: String, name: String? = nil, objects: [AudioObjectID], playing: Bool = true, otherOutput: Bool = false) -> AppAudioSource {
        AppAudioSource(id: id, name: name ?? id, iconPath: nil, processObjects: objects.sorted(), isPlaying: playing, usesOtherOutput: otherOutput)
    }

    private func process(_ object: AudioObjectID, pid: pid_t, playing: Bool, devices: [AudioObjectID] = []) -> AppAudioGrouping.Process {
        AppAudioGrouping.Process(objectID: object, pid: pid, isRunningOutput: playing, outputDevices: devices)
    }
}

final class AppVolumeRendererTests: XCTestCase {
    func testStereoIsCopiedAtTheGain() {
        let input: [[Float]] = [[0.5, -0.5, 1, -1]] // 2 frames, interleaved stereo
        let result = render(input: input, inputChannels: [2], outputChannels: [2], frames: 2, current: 0.5, target: 0.5)
        XCTAssertEqual(result.output[0], [0.25, -0.25, 0.5, -0.5])
        XCTAssertTrue(result.heard)
    }

    func testMonoInputFillsBothSidesAndExtraChannelsAreSilent() {
        let result = render(input: [[1, 0.5]], inputChannels: [1], outputChannels: [4], frames: 2, current: 1, target: 1)
        XCTAssertEqual(result.output[0], [1, 1, 0, 0, 0.5, 0.5, 0, 0])
    }

    func testNonInterleavedOutput() {
        let result = render(input: [[0.2, 0.4, 0.6, 0.8]], inputChannels: [2], outputChannels: [1, 1], frames: 2, current: 1, target: 1)
        XCTAssertEqual(result.output[0], [0.2, 0.6])
        XCTAssertEqual(result.output[1], [0.4, 0.8])
    }

    func testGainRampsAcrossTheBufferAndEndsAtTheTarget() {
        let result = render(input: [[1, 1, 1, 1, 1, 1, 1, 1]], inputChannels: [2], outputChannels: [2], frames: 4, current: 1, target: 0)
        let left = stride(from: 0, to: 8, by: 2).map { result.output[0][$0] }
        XCTAssertEqual(left[0], 1, accuracy: 1e-6)
        XCTAssertTrue(zip(left, left.dropFirst()).allSatisfy { $0 > $1 })
        XCTAssertEqual(result.endGain, 0)
    }

    func testDeviceInputsBeforeTheTapAreIgnored() {
        // A headset microphone stream first, then the tap's stereo stream.
        let result = render(input: [[0.9, 0.9], [0.1, 0.2, 0.3, 0.4]], inputChannels: [1, 2], outputChannels: [2], frames: 2, current: 1, target: 1, skip: 1)
        XCTAssertEqual(result.output[0], [0.1, 0.2, 0.3, 0.4])
    }

    func testSilenceIsNotHeard() {
        let result = render(input: [[0, 0, 0, 0]], inputChannels: [2], outputChannels: [2], frames: 2, current: 1, target: 1)
        XCTAssertFalse(result.heard)
        XCTAssertEqual(result.output[0], [0, 0, 0, 0])
    }

    private func render(
        input: [[Float]], inputChannels: [Int], outputChannels: [Int], frames: Int, current: Float, target: Float, skip: Int = 0
    ) -> (output: [[Float]], heard: Bool, endGain: Float) {
        let inList = AudioBufferList.allocate(maximumBuffers: input.count)
        let outList = AudioBufferList.allocate(maximumBuffers: outputChannels.count)
        defer {
            for buffer in inList { buffer.mData?.deallocate() }
            for buffer in outList { buffer.mData?.deallocate() }
            free(inList.unsafeMutablePointer)
            free(outList.unsafeMutablePointer)
        }
        for (index, samples) in input.enumerated() {
            let data = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
            data.initialize(from: samples, count: samples.count)
            inList[index] = AudioBuffer(mNumberChannels: UInt32(inputChannels[index]), mDataByteSize: UInt32(samples.count * 4), mData: data)
        }
        for (index, channels) in outputChannels.enumerated() {
            let count = channels * frames
            let data = UnsafeMutablePointer<Float>.allocate(capacity: count)
            data.initialize(repeating: 9, count: count)
            outList[index] = AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(count * 4), mData: data)
        }
        var state = AppVolumeRenderState(targetGain: target, currentGain: current, heardSignal: false, skippedInputBuffers: skip)
        AppVolumeRenderer.render(input: inList, output: outList, state: &state)
        let output = outList.map { buffer in
            Array(UnsafeBufferPointer(start: buffer.mData!.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / 4))
        }
        return (output, state.heardSignal, state.currentGain)
    }
}
