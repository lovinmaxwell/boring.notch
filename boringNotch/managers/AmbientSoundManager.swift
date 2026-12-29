//
//  AmbientSoundManager.swift
//  boringNotch
//
//  Focus soundscapes for the Timer tab. Noise colors, rain, ocean and
//  binaural beats are synthesized in real time with AVAudioEngine, so they
//  need no bundled audio and no network access. The user's own audio files
//  can play instead (UserFocusSounds).
//

import AVFoundation
import Combine
import Defaults
import Foundation

// Lives on the audio render thread. Plain value math only — no locks, no
// allocation. Parameters written from the main thread are simple scalars; the
// occasional benign race only nudges a float and is inaudible.
final class NoiseGenerator: @unchecked Sendable {
    enum Mode: Int {
        case white, pink, brown, rain, ocean, binaural
    }

    var mode: Mode = .brown
    var gain: Float = 0.6
    var carrier: Double = 200   // binaural base frequency (Hz)
    var beat: Double = 10       // binaural L/R offset (Hz)

    // Filter / integrator state
    private var brown: Float = 0
    private var pink0: Float = 0, pink1: Float = 0, pink2: Float = 0
    private var pink3: Float = 0, pink4: Float = 0, pink5: Float = 0, pink6: Float = 0
    private var oceanPhase: Double = 0
    private var leftPhase: Double = 0
    private var rightPhase: Double = 0

    @inline(__always) private func white() -> Float { Float.random(in: -1...1) }

    /// Produces one stereo frame as (left, right).
    func next(sampleRate: Double) -> (Float, Float) {
        switch mode {
        case .binaural:
            let twoPi = 2.0 * Double.pi
            leftPhase += twoPi * carrier / sampleRate
            rightPhase += twoPi * (carrier + beat) / sampleRate
            if leftPhase > twoPi { leftPhase -= twoPi }
            if rightPhase > twoPi { rightPhase -= twoPi }
            // A touch of brown noise underneath keeps pure tones from feeling clinical.
            let w = white()
            brown = (brown + 0.02 * w) / 1.02
            let bed = brown * 1.2 * 0.15
            let l = (Float(sin(leftPhase)) * 0.5 + bed) * gain
            let r = (Float(sin(rightPhase)) * 0.5 + bed) * gain
            return (l, r)

        case .white:
            let s = white() * 0.4 * gain
            return (s, s)

        case .pink:
            let w = white()
            pink0 = 0.99886 * pink0 + w * 0.0555179
            pink1 = 0.99332 * pink1 + w * 0.0750759
            pink2 = 0.96900 * pink2 + w * 0.1538520
            pink3 = 0.86650 * pink3 + w * 0.3104856
            pink4 = 0.55000 * pink4 + w * 0.5329522
            pink5 = -0.7616 * pink5 - w * 0.0168980
            let pink = pink0 + pink1 + pink2 + pink3 + pink4 + pink5 + pink6 + w * 0.5362
            pink6 = w * 0.115926
            let s = pink * 0.11 * gain
            return (s, s)

        case .brown:
            let w = white()
            brown = (brown + 0.02 * w) / 1.02
            let s = brown * 3.2 * gain
            return (s, s)

        case .rain:
            // Brown bed for the "wash", plus sparse bright droplets on top.
            let w = white()
            brown = (brown + 0.02 * w) / 1.02
            let bed = brown * 2.2
            let drop = abs(w) > 0.992 ? w * 1.6 : 0
            let s = (bed + drop) * 0.5 * gain
            return (s, s)

        case .ocean:
            // Brown noise swelling with a slow (~0.08 Hz) wave envelope.
            let w = white()
            brown = (brown + 0.02 * w) / 1.02
            oceanPhase += 2.0 * Double.pi * 0.08 / sampleRate
            if oceanPhase > 2.0 * Double.pi { oceanPhase -= 2.0 * Double.pi }
            let env = Float((sin(oceanPhase) + 1.0) / 2.0) // 0...1
            let s = brown * 3.4 * (0.18 + 0.82 * env) * gain
            return (s, s)
        }
    }

    /// Builds the render block outside any actor so it never inherits
    /// main-actor isolation; it runs on the real-time audio thread.
    nonisolated static func renderBlock(for generator: NoiseGenerator, sampleRate: Double) -> AVAudioSourceNodeRenderBlock {
        return { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            // Non-interleaved float buffers: [0] = L, [1] = R.
            let left = abl[0].mData?.assumingMemoryBound(to: Float.self)
            let right = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : left
            for frame in 0..<Int(frameCount) {
                let (l, r) = generator.next(sampleRate: sampleRate)
                left?[frame] = l
                right?[frame] = r
            }
            return noErr
        }
    }
}

@MainActor
final class AmbientSoundManager: ObservableObject {
    static let shared = AmbientSoundManager()

    enum Sound: String, CaseIterable, Identifiable {
        case brown, pink, white, rain, ocean, focus, calm, deep
        var id: String { rawValue }

        var label: String {
            switch self {
            case .brown: return String(localized: "Brown noise")
            case .pink: return String(localized: "Pink noise")
            case .white: return String(localized: "White noise")
            case .rain: return String(localized: "Rain")
            case .ocean: return String(localized: "Ocean")
            case .focus: return String(localized: "Focus beats")
            case .calm: return String(localized: "Calm beats")
            case .deep: return String(localized: "Deep beats")
            }
        }

        var icon: String {
            switch self {
            case .brown: return "waveform.path"
            case .pink: return "waveform"
            case .white: return "aqi.medium"
            case .rain: return "cloud.rain.fill"
            case .ocean: return "water.waves"
            case .focus: return "brain.head.profile"
            case .calm: return "leaf.fill"
            case .deep: return "moon.zzz.fill"
            }
        }

        fileprivate var noiseMode: NoiseGenerator.Mode {
            switch self {
            case .white: return .white
            case .pink: return .pink
            case .brown: return .brown
            case .rain: return .rain
            case .ocean: return .ocean
            case .focus, .calm, .deep: return .binaural
            }
        }

        // Binaural carrier/beat presets (Hz). Beat freq targets a brainwave band.
        fileprivate var binaural: (carrier: Double, beat: Double)? {
            switch self {
            case .focus: return (210, 14)  // beta-ish — alert focus
            case .calm: return (180, 10)   // alpha — relaxed
            case .deep: return (140, 4)    // theta — deep work
            default: return nil
            }
        }
    }

    @Published private(set) var current: Sound?
    @Published var volume: Double {
        didSet {
            Defaults[.pomodoroAmbientVolume] = volume
            applyVolume()
            UserFocusSounds.shared.setVolume(volume)
        }
    }

    private let engine = AVAudioEngine()
    private let generator = NoiseGenerator()
    private var engineConfigured = false
    private var cancellables = Set<AnyCancellable>()

    private init() {
        volume = Defaults[.pomodoroAmbientVolume]

        // Silence the soundscape as soon as the feature (or the timer) is turned off.
        Defaults.publisher(keys: .enablePomodoro, .pomodoroAmbientSounds, options: [])
            .sink { [weak self] in
                Task { @MainActor in
                    guard let self, !(Defaults[.enablePomodoro] && Defaults[.pomodoroAmbientSounds]) else { return }
                    self.stop()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Controls

    /// Tap a sound to start it; tap the active one again to stop.
    func toggle(_ sound: Sound) {
        if current == sound {
            stop()
        } else {
            play(sound)
        }
    }

    func play(_ sound: Sound) {
        UserFocusSounds.shared.stop()
        configureEngineIfNeeded()
        generator.mode = sound.noiseMode
        if let b = sound.binaural {
            generator.carrier = b.carrier
            generator.beat = b.beat
        }
        applyVolume()
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                print("Ambient engine start failed: \(error)")
                current = nil
                return
            }
        }
        current = sound
    }

    func stop() {
        if engine.isRunning { engine.pause() }
        current = nil
        UserFocusSounds.shared.stop()
    }

    /// Plays the user's own files (asking for them the first time), or stops them.
    func toggleOwnFiles() {
        let own = UserFocusSounds.shared
        if own.isPlaying {
            own.stop()
            return
        }
        if engine.isRunning { engine.pause() }
        current = nil
        guard own.hasFiles || own.chooseFiles() else { return }
        own.play(volume: volume)
    }

    // MARK: - Synthesis

    private func configureEngineIfNeeded() {
        guard !engineConfigured,
              let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2) else { return }
        let node = AVAudioSourceNode(
            format: format,
            renderBlock: NoiseGenerator.renderBlock(for: generator, sampleRate: format.sampleRate)
        )
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engineConfigured = true
    }

    private func applyVolume() {
        generator.gain = Float(volume)
        engine.mainMixerNode.outputVolume = Float(volume)
    }
}
