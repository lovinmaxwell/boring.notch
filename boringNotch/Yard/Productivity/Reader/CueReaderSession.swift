//
//  CueReaderSession.swift
//  Notchyard
//
//  One reading session: the script laid out in words, the reading position, paced
//  scrolling, and optional voice following with on-device speech recognition. The
//  microphone runs only while voice following is playing; it turns off on pause, on
//  close and on any recognition failure.
//

import AVFoundation
import Combine
import Defaults
import Speech
import SwiftUI

@MainActor
final class CueReaderSession: ObservableObject {
    static let shared = CueReaderSession()

    enum VoiceState: Equatable {
        case off
        case starting
        case listening
        case failed(String)
    }

    @Published private(set) var scriptID: UUID?
    @Published private(set) var title = ""
    @Published private(set) var paragraphs: [String] = []
    @Published private(set) var words: [ScriptWord] = []
    /// Index of each paragraph's first word in `words`.
    private(set) var paragraphStarts: [Int] = []
    @Published private(set) var isPlaying = false
    @Published private(set) var voiceState: VoiceState = .off
    /// Reading position in words at `anchorDate` (fractional while pacing).
    @Published private(set) var anchorPosition: Double = 0
    @Published private(set) var anchorDate = Date()

    private let listener = SpeechListener()
    private var normalizedWords: [String] = []
    private var cancellables = Set<AnyCancellable>()

    private init() {
        Defaults.publisher(.cueReaderEnabled, options: [])
            .sink { change in
                guard !change.newValue else { return }
                Task { @MainActor in CueReaderPanelController.shared.close() }
            }
            .store(in: &cancellables)
        // Changing the speed mid-read keeps the current place.
        Defaults.publisher(.cueReaderWordsPerMinute, options: [])
            .sink { [weak self] _ in Task { @MainActor in self?.reanchor() } }
            .store(in: &cancellables)
        Defaults.publisher(.cueReaderVoiceFollow, options: [])
            .sink { [weak self] _ in Task { @MainActor in self?.pause() } }
            .store(in: &cancellables)
    }

    var usesVoice: Bool { Defaults[.cueReaderVoiceFollow] }

    /// The reading position (in words) at `date`.
    func position(at date: Date) -> Double {
        guard isPlaying, !usesVoice else { return anchorPosition }
        let advanced = anchorPosition + date.timeIntervalSince(anchorDate) * Defaults[.cueReaderWordsPerMinute] / 60
        return min(Double(words.count), advanced)
    }

    var isAtEnd: Bool { anchorPosition >= Double(words.count) }

    // MARK: - Session

    func load(_ script: CueScript) {
        stopListening()
        isPlaying = false
        scriptID = script.id
        title = script.title
        let layout = SpeechFollower.layout(of: script.text)
        paragraphs = layout.paragraphs
        words = layout.words
        normalizedWords = layout.words.map(\.normalized)
        paragraphStarts = CueReaderLayout.paragraphStarts(words: layout.words, paragraphCount: layout.paragraphs.count)
        anchorPosition = 0
        anchorDate = Date()
        voiceState = .off
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard !words.isEmpty else { return }
        if isAtEnd { anchorPosition = 0 }
        anchorDate = Date()
        isPlaying = true
        if usesVoice { startListening() }
    }

    func pause() {
        anchorPosition = position(at: Date())
        anchorDate = Date()
        isPlaying = false
        stopListening()
    }

    func restart() {
        pause()
        anchorPosition = 0
    }

    /// Moves the position by `delta` words (scroll wheel, arrow buttons).
    func nudge(by delta: Double) {
        anchorPosition = min(Double(words.count), max(0, position(at: Date()) + delta))
        anchorDate = Date()
    }

    func end() {
        pause()
        voiceState = .off
    }

    private func reanchor() {
        anchorPosition = position(at: Date())
        anchorDate = Date()
    }

    /// Paced reading stops by itself at the end of the script.
    func checkEnd(at date: Date) {
        if isPlaying, !usesVoice, position(at: date) >= Double(words.count) {
            anchorPosition = Double(words.count)
            isPlaying = false
        }
    }

    // MARK: - Voice following

    private func startListening() {
        voiceState = .starting
        listener.start(
            contextualWords: Array(Set(words.map { String(paragraphs[$0.paragraph][$0.range]) }.filter { $0.count > 5 }).prefix(100)),
            onWords: { [weak self] heard in
                Task { @MainActor in self?.heard(heard) }
            },
            onListening: { [weak self] in
                Task { @MainActor in
                    guard let self, self.isPlaying else { return }
                    self.voiceState = .listening
                }
            },
            onFailure: { [weak self] message in
                Task { @MainActor in self?.voiceFailed(message) }
            }
        )
    }

    private func stopListening() {
        listener.stop()
        if voiceState == .listening || voiceState == .starting { voiceState = .off }
    }

    private func heard(_ heard: [String]) {
        guard isPlaying, usesVoice else { return }
        let current = Int(anchorPosition.rounded(.down))
        guard let next = SpeechFollower.advance(script: normalizedWords, position: current, heard: heard),
              next != current else { return }
        withAnimation(.easeOut(duration: 0.45)) {
            anchorPosition = Double(next)
            anchorDate = Date()
        }
        if next >= words.count { pause() }
    }

    private func voiceFailed(_ message: String) {
        listener.stop()
        anchorDate = Date()
        isPlaying = false
        voiceState = .failed(message)
    }
}

/// Microphone plus on-device speech recognition. Never sends audio off the Mac: it refuses
/// to start when the recognizer cannot run on-device for the current language.
private final class SpeechListener: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var active = false
    private var tapInstalled = false
    private var contextualWords: [String] = []
    private var onWords: (([String]) -> Void)?
    private var onFailure: ((String) -> Void)?

    func start(contextualWords: [String], onWords: @escaping ([String]) -> Void, onListening: @escaping () -> Void, onFailure: @escaping (String) -> Void) {
        stop()
        self.contextualWords = contextualWords
        self.onWords = onWords
        self.onFailure = onFailure
        Self.requestPermissions { [weak self] problem in
            guard let self else { return }
            if let problem {
                onFailure(problem)
                return
            }
            DispatchQueue.main.async {
                do {
                    try self.begin()
                    onListening()
                } catch {
                    self.stop()
                    onFailure(error.localizedDescription)
                }
            }
        }
    }

    func stop() {
        active = false
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    private func begin() throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer() else {
            throw ListenerError(String(localized: "Speech recognition isn't available for your language."))
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw ListenerError(String(localized: "On-device speech recognition isn't available for \(recognizer.locale.localizedString(forIdentifier: recognizer.locale.identifier) ?? recognizer.locale.identifier). Voice following needs it so audio never leaves your Mac."))
        }
        guard recognizer.isAvailable else {
            throw ListenerError(String(localized: "Speech recognition is busy or unavailable right now."))
        }
        self.recognizer = recognizer
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw ListenerError(String(localized: "No microphone input is available."))
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.request?.append(buffer)
        }
        tapInstalled = true
        engine.prepare()
        try engine.start()
        active = true
        startTask()
    }

    /// A recognition task ends after a pause or about a minute; a new one continues seamlessly.
    private func startTask() {
        guard active, let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = contextualWords
        self.request?.endAudio()
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self, self.active else { return }
            if let result {
                let heard = result.bestTranscription.segments.suffix(SpeechFollower.tailLength).map(\.substring)
                self.onWords?(heard)
                if result.isFinal {
                    DispatchQueue.main.async { self.startTask() }
                    return
                }
            }
            if let error {
                let code = (error as NSError).code
                // 1110: no speech heard; 216 / 301: the task was replaced. Keep listening.
                if [1110, 216, 301].contains(code) {
                    DispatchQueue.main.async { self.startTask() }
                } else {
                    let message = error.localizedDescription
                    DispatchQueue.main.async {
                        self.stop()
                        self.onFailure?(message)
                    }
                }
            }
        }
    }

    private static func requestPermissions(_ completion: @escaping @Sendable (String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                completion(String(localized: "Speech recognition permission is off. Turn it on in System Settings › Privacy & Security › Speech Recognition."))
                return
            }
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                completion(granted ? nil : String(localized: "Microphone permission is off. Turn it on in System Settings › Privacy & Security › Microphone."))
            }
        }
    }
}

private struct ListenerError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Maps a reading position to a place in the laid-out text.
enum CueReaderLayout {
    static func paragraphStarts(words: [ScriptWord], paragraphCount: Int) -> [Int] {
        var starts = Array(repeating: words.count, count: paragraphCount)
        for (index, word) in words.enumerated().reversed() {
            starts[word.paragraph] = index
        }
        // A paragraph without words starts where the next one does.
        for paragraph in stride(from: paragraphCount - 2, through: 0, by: -1) where starts[paragraph] > starts[paragraph + 1] {
            starts[paragraph] = starts[paragraph + 1]
        }
        return starts
    }

    /// The vertical offset of `position` inside the text, estimated linearly through its
    /// paragraph from the measured paragraph frames.
    static func offset(for position: Double, starts: [Int], wordCount: Int, frames: [Int: CGRect]) -> CGFloat {
        guard !starts.isEmpty else { return 0 }
        let clamped = min(max(0, position), Double(wordCount))
        var paragraph = 0
        for (index, start) in starts.enumerated() where Double(start) <= clamped {
            paragraph = index
        }
        let start = starts[paragraph]
        let end = paragraph + 1 < starts.count ? starts[paragraph + 1] : wordCount
        guard let frame = frames[paragraph] else { return 0 }
        let count = max(1, end - start)
        let fraction = min(1, max(0, (clamped - Double(start)) / Double(count)))
        return frame.minY + frame.height * CGFloat(fraction)
    }
}
