//
//  CueReaderPanel.swift
//  Notchyard
//
//  The reading panel: a dark card just under the notch, close to the camera, with the text
//  scrolling past a reading line. Controls appear when the pointer is over it.
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
final class CueReaderPanelController {
    static let shared = CueReaderPanelController()

    private var panel: NSPanel?
    private var cancellables = Set<AnyCancellable>()

    var isOpen: Bool { panel != nil }

    func open(_ script: CueScript) {
        guard Defaults[.cueReaderEnabled] else { return }
        CueReaderSession.shared.load(script)
        if panel == nil { makePanel() }
        position()
        panel?.orderFrontRegardless()
    }

    func close() {
        CueReaderSession.shared.end()
        panel?.orderOut(nil)
        panel = nil
    }

    private func makePanel() {
        let size = Self.panelSize
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.contentView = NSHostingView(rootView: CueReaderPanelView())
        self.panel = panel
        cancellables.removeAll()
        Defaults.publisher(keys: .cueReaderPanelWidth, .cueReaderPanelHeight, options: [])
            .sink { [weak self] in Task { @MainActor in self?.position() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.position() } }
            .store(in: &cancellables)
    }

    private static var panelSize: CGSize {
        CGSize(width: Defaults[.cueReaderPanelWidth], height: Defaults[.cueReaderPanelHeight])
    }

    /// The screen with a camera notch (the built-in display), else the main screen.
    private static var cameraScreen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    private func position() {
        guard let panel, let screen = Self.cameraScreen else { return }
        let frame = CueReaderPlacement.frame(panel: Self.panelSize, screen: screen.frame, topInset: max(screen.safeAreaInsets.top, NSStatusBar.system.thickness))
        panel.setFrame(frame, display: true)
    }
}

enum CueReaderPlacement {
    /// Centred horizontally, its top edge just under the notch (or menu bar).
    static func frame(panel: CGSize, screen: CGRect, topInset: CGFloat, gap: CGFloat = 4) -> CGRect {
        let width = min(panel.width, screen.width - 20)
        let height = min(panel.height, screen.height / 2)
        return CGRect(
            x: (screen.midX - width / 2).rounded(),
            y: (screen.maxY - topInset - gap - height).rounded(),
            width: width,
            height: height
        )
    }
}

struct CueReaderPanelView: View {
    @ObservedObject private var session = CueReaderSession.shared
    @Default(.cueReaderFontSize) private var fontSize
    @Default(.cueReaderMirrored) private var mirrored
    @Default(.cueReaderWordsPerMinute) private var wordsPerMinute
    @Default(.cueReaderVoiceFollow) private var voiceFollow
    @State private var frames: [Int: CGRect] = [:]
    @State private var hovering = false
    @State private var scrollSteps = WheelStepAccumulator(threshold: 8)

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.94))

            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !(session.isPlaying && !voiceFollow))) { context in
                let position = session.position(at: context.date)
                textColumn(position: position)
                    .onChange(of: Int(position)) { _, _ in session.checkEnd(at: context.date) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .background(ScrollWheelCatcher { delta in
                let steps = scrollSteps.add(delta)
                if steps != 0 { session.nudge(by: Double(-steps)) }
            })

            readingLine

            if hovering || !session.isPlaying {
                controls
                    .padding(8)
                    .transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.2), value: hovering)
        .animation(.easeOut(duration: 0.2), value: session.isPlaying)
    }

    private func textColumn(position: Double) -> some View {
        GeometryReader { geometry in
            let readingY = geometry.size.height * 0.28
            let offset = CueReaderLayout.offset(for: position, starts: session.paragraphStarts, wordCount: session.words.count, frames: frames)
            VStack(alignment: .leading, spacing: fontSize * 0.7) {
                ForEach(Array(session.paragraphs.enumerated()), id: \.offset) { index, text in
                    CueParagraphView(
                        text: text,
                        words: wordRanges(in: index),
                        readCount: readCount(in: index, position: position),
                        fontSize: fontSize
                    )
                    .equatable()
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: CueParagraphFramesKey.self, value: [index: proxy.frame(in: .named("cueText"))])
                    })
                }
            }
            .padding(.horizontal, 22)
            .frame(width: geometry.size.width, alignment: .leading)
            .coordinateSpace(name: "cueText")
            .onPreferenceChange(CueParagraphFramesKey.self) { frames = $0 }
            .offset(y: readingY - offset)
        }
        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
    }

    private var readingLine: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: fontSize * 1.35)
                .position(x: geometry.size.width / 2, y: geometry.size.height * 0.28 + fontSize * 0.6)
        }
        .allowsHitTesting(false)
    }

    private func wordRanges(in paragraph: Int) -> [Range<String.Index>] {
        guard paragraph < session.paragraphStarts.count else { return [] }
        let start = session.paragraphStarts[paragraph]
        let end = paragraph + 1 < session.paragraphStarts.count ? session.paragraphStarts[paragraph + 1] : session.words.count
        return session.words[start..<max(start, end)].map(\.range)
    }

    private func readCount(in paragraph: Int, position: Double) -> Int {
        guard paragraph < session.paragraphStarts.count else { return 0 }
        let start = session.paragraphStarts[paragraph]
        return max(0, Int(position.rounded(.down)) - start)
    }

    private var controls: some View {
        HStack(spacing: 6) {
            control("arrow.counterclockwise", help: "Back to the start") { session.restart() }
            control(session.isPlaying ? "pause.fill" : "play.fill", help: session.isPlaying ? "Pause" : "Start", prominent: true) {
                session.togglePlay()
            }
            if voiceFollow {
                voiceStatus
            } else {
                control("tortoise.fill", help: "Slower") { wordsPerMinute = max(60, wordsPerMinute - 10) }
                Text("\(Int(wordsPerMinute)) wpm")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(minWidth: 52)
                control("hare.fill", help: "Faster") { wordsPerMinute = min(260, wordsPerMinute + 10) }
            }
            Spacer(minLength: 4)
            control("textformat.size.smaller", help: "Smaller text") { fontSize = max(14, fontSize - 2) }
            control("textformat.size.larger", help: "Larger text") { fontSize = min(48, fontSize + 2) }
            control("arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Mirror", active: mirrored) { mirrored.toggle() }
            control(voiceFollow ? "mic.fill" : "mic.slash", help: voiceFollow ? "Voice following is on" : "Voice following is off", active: voiceFollow) {
                voiceFollow.toggle()
            }
            control("xmark", help: "Close") { CueReaderPanelController.shared.close() }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color(white: 0.16).opacity(0.96)))
    }

    @ViewBuilder
    private var voiceStatus: some View {
        switch session.voiceState {
        case .off:
            Text("Press play and start reading")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.6))
        case .starting:
            ProgressView().controlSize(.mini)
        case .listening:
            Label("Listening", systemImage: "waveform")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "mic.slash.fill")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
                .lineLimit(2)
                .help(message)
        }
    }

    private func control(_ icon: String, help: LocalizedStringKey, prominent: Bool = false, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(prominent ? Color.black : (active ? Color.yellow : Color.white))
                .frame(width: 24, height: 24)
                .background(Circle().fill(prominent ? Color.white : Color.white.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// One paragraph with the words already read dimmed and the current word marked.
struct CueParagraphView: View, Equatable {
    let text: String
    let words: [Range<String.Index>]
    let readCount: Int
    let fontSize: Double

    var body: some View {
        Text(attributed)
            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
            .lineSpacing(fontSize * 0.2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributed: AttributedString {
        var result = AttributedString(text)
        result.foregroundColor = .white
        if readCount > 0, let last = words[safe: min(readCount, words.count) - 1],
           let range = Range(NSRange(text.startIndex..<last.upperBound, in: text), in: result) {
            result[range].foregroundColor = Color.white.opacity(0.32)
        }
        if readCount < words.count, let current = words[safe: readCount],
           let range = Range(NSRange(current, in: text), in: result) {
            result[range].foregroundColor = Color.yellow
        }
        return result
    }
}

private struct CueParagraphFramesKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
