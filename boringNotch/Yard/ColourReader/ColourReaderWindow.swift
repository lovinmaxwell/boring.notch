//
//  ColourReaderWindow.swift
//  Notchyard
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  The colour reader's full-screen page on the built-in display: a Metal layer that can
//  light brighter than white (extended dynamic range) under a SwiftUI overlay with the
//  words, the colour and its values. Everything it says sits in the lower half, since the
//  top is covered by what is held there.
//

import AppKit
import Metal
import QuartzCore
import SwiftUI

final class ColourReaderWindow: NSWindow {
    let lamp: ColourLampView

    @MainActor
    init(screen: NSScreen, controller: ColourReaderController) {
        let bounds = NSRect(origin: .zero, size: screen.frame.size)
        lamp = ColourLampView(frame: bounds, screen: screen)
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let root = NSView(frame: bounds)
        lamp.autoresizingMask = [.width, .height]
        root.addSubview(lamp)
        let overlay = NSHostingView(rootView: ColourReaderOverlay(controller: controller, notchDepth: screen.safeAreaInsets.top))
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        root.addSubview(overlay)
        contentView = root
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The light: a plain fill in extended linear sRGB, where 1 is the page's white and more
/// is brighter than white, up to what the screen can give.
final class ColourLampView: NSView {
    /// The brightest white requested during a scan; the system caps it at the screen's
    /// current headroom.
    let peak: Double

    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private var value: Double = -1

    init(frame: NSRect, screen: NSScreen) {
        peak = min(16, max(1, Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)))
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func makeBackingLayer() -> CALayer {
        guard let device else { return CALayer() }
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .rgba16Float
        layer.wantsExtendedDynamicRangeContent = true
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        layer.framebufferOnly = true
        return layer
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        render()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        render()
    }

    func show(_ newValue: Double) {
        guard newValue != value else { return }
        value = newValue
        render()
    }

    private func render() {
        let level = max(0, value)
        guard let metalLayer = layer as? CAMetalLayer, let queue, window != nil else {
            // No Metal: a plain page, which still works but lights the object less.
            layer?.backgroundColor = CGColor(gray: min(1, level), alpha: 1)
            return
        }
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard metalLayer.drawableSize.width > 0,
              let drawable = metalLayer.nextDrawable(),
              let buffer = queue.makeCommandBuffer()
        else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: level, green: level, blue: level, alpha: 1)
        buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

// MARK: - Words

/// What the reader says, in one place.
enum ColourReaderText {
    struct Line {
        let title: String
        let detail: String
    }

    static func unavailable(_ reason: ColourReaderUnavailable) -> Line {
        let trueTone = String(localized: "It needs a MacBook with True Tone: a MacBook Pro from 2018 on, or a MacBook Air from 2019 on.")
        switch reason {
        case .noBuiltInDisplay:
            return Line(
                title: String(localized: "Open your MacBook's lid"),
                detail: String(localized: "The colour reader lights what you hold with the MacBook's own screen and reads it with the light sensor beside the camera, so it needs the built-in screen with the lid open. Macs without a built-in screen can't use it.")
            )
        case .noSensorAccess:
            return Line(
                title: String(localized: "The light sensor can't be read on this version of macOS"),
                detail: String(localized: "The colour reader reads the sensor through private macOS calls, and this version of macOS doesn't offer them.")
            )
        case .noLightSensor:
            return Line(title: String(localized: "This Mac has no light sensor the colour reader can read"), detail: trueTone)
        case .noColourChannels:
            return Line(title: String(localized: "This Mac's light sensor can't see colour"), detail: trueTone)
        case .sensorLost:
            return Line(
                title: String(localized: "The light sensor stopped answering"),
                detail: String(localized: "Close the colour reader and open it again.")
            )
        }
    }

    static func message(_ message: ColourReaderController.Message) -> Line {
        switch message {
        case .whiteSet:
            return Line(
                title: String(localized: "White is set for this Mac"),
                detail: String(localized: "Every colour is now measured against it. Take the paper away and hold up anything.")
            )
        case .problem(let problem):
            switch problem {
            case .sensorSilent:
                return Line(
                    title: String(localized: "The light sensor didn't answer"),
                    detail: String(localized: "Take it away and try again.")
                )
            case .nothingCameBack:
                return Line(
                    title: String(localized: "Nothing came back"),
                    detail: String(localized: "Press it flat on the glass, just under the camera, and try again. Very dark things can't be read.")
                )
            case .screenTooDim:
                return Line(
                    title: String(localized: "Turn the brightness up"),
                    detail: String(localized: "The screen needs to be at least halfway up to light what you hold.")
                )
            case .moved:
                return Line(
                    title: String(localized: "It moved"),
                    detail: String(localized: "Take it away, then hold it still against the glass to try again.")
                )
            case .roomTooBright:
                return Line(
                    title: String(localized: "Too much room light"),
                    detail: String(localized: "Press it flat so it covers the sensor, or turn away from the lamp or window, and try again.")
                )
            case .unsteadyLight:
                return Line(
                    title: String(localized: "The room's light changed"),
                    detail: String(localized: "A lamp or the daylight changed while it measured. Take it away and try again.")
                )
            case .notWhite:
                return Line(
                    title: String(localized: "That doesn't look white"),
                    detail: String(localized: "Use plain white paper, pressed flat just under the camera, and try again.")
                )
            }
        }
    }
}

// MARK: - Overlay

struct ColourReaderOverlay: View {
    @ObservedObject var controller: ColourReaderController
    let notchDepth: CGFloat

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                background(in: proxy.size)
                VStack(spacing: 0) {
                    Spacer(minLength: proxy.size.height * 0.5)
                    centre
                        .frame(maxWidth: min(760, proxy.size.width - 80))
                    Spacer(minLength: 24)
                    bottomBar
                        .padding(.horizontal, 40)
                        .padding(.bottom, 28)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .foregroundStyle(ink)
        .animation(controller.reduceMotion ? .easeInOut(duration: 0.4) : .easeOut(duration: 0.25), value: controller.message)
    }

    // MARK: Background

    @ViewBuilder
    private func background(in size: CGSize) -> some View {
        switch controller.phase {
        case .notice, .unavailable:
            Color.clear
        case .scanning:
            Color.clear
        case .pouring:
            if let colour = controller.pourColour {
                PourView(colour: colour, size: size, duration: controller.timeline.pour, reduceMotion: controller.reduceMotion)
            }
        case .watching, .holding:
            if let chip = controller.chip {
                ZStack(alignment: .top) {
                    chip.swiftUIColor
                    // A soft white glow under the camera lights what is held there over a
                    // dark colour, so it can still be noticed.
                    Ellipse()
                        .fill(RadialGradient(colors: [.white.opacity(0.85), .white.opacity(0)], center: .center, startRadius: 0, endRadius: 170))
                        .frame(width: 520, height: 260)
                        .offset(y: -130)
                }
            }
        }
    }

    // MARK: Centre

    @ViewBuilder
    private var centre: some View {
        switch controller.phase {
        case .notice:
            notice
        case .unavailable(let reason):
            let text = ColourReaderText.unavailable(reason)
            prompt(text.title, detail: text.detail)
            Button("Close") { controller.close() }
                .controlSize(.large)
                .padding(.top, 24)
        case .holding:
            prompt(String(localized: "Hold still"), detail: nil, muted: true)
            progressBar
        case .scanning(let step):
            scanWord(step)
            progressBar
        case .pouring:
            prompt(String(localized: "Got it"), detail: nil, muted: true)
        case .watching:
            if let message = controller.message {
                let text = ColourReaderText.message(message)
                prompt(text.title, detail: text.detail)
            } else if controller.mode == .calibrate {
                prompt(
                    String(localized: "Hold plain white paper against the top of the screen"),
                    detail: String(localized: "Every colour on this Mac is then measured against it. Press it flat just under the camera, or press Space to read it now.")
                )
            } else if let chip = controller.chip {
                result(chip)
            } else {
                prompt(
                    String(localized: "Hold something against the top of the screen"),
                    detail: String(localized: "Press it flat on the glass, just under the camera, and hold still. The screen goes white, black for a moment, then white again. Press Space if it doesn't start.")
                )
            }
        }
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Before you start")
                .font(.system(size: 30, weight: .semibold))
            Text("While it measures, the screen turns bright white, goes black for a moment and lights up again. If flashing or bright light can affect you, for example with photosensitive epilepsy, don't use the colour reader.")
            Text("The camera stays off. The light sensor beside it measures the light that bounces back. Turn the brightness at least halfway up; the reader raises it for the reading if needed and puts it back when you close it.")
            Text(calibrationNote)
            HStack(spacing: 12) {
                Spacer()
                Button("Not now") { controller.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Continue") { controller.acceptNotice() }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 8)
        }
        .font(.system(size: 16))
        .foregroundStyle(.white)
        .padding(32)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.13)))
        .colorScheme(.dark)
    }

    private func prompt(_ title: String, detail: String?, muted: Bool = false) -> some View {
        VStack(spacing: 14) {
            Text(title)
                .font(.system(size: 42, weight: .semibold))
                .tracking(-0.8)
                .opacity(muted ? 0.6 : 1)
            if let detail {
                Text(detail)
                    .font(.system(size: 18))
                    .opacity(0.75)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func scanWord(_ step: ColourScanStep) -> some View {
        let word: String
        switch step {
        case .firstWhite: word = String(localized: "Lighting it")
        case .black: word = String(localized: "Reading the room")
        case .secondWhite, .done: word = String(localized: "Reading its colour")
        }
        // Mid grey reads on the white and on the black.
        return Text(word)
            .font(.system(size: 42, weight: .semibold))
            .tracking(-0.8)
            .foregroundStyle(Color(white: 0.45))
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.5).opacity(0.28))
                Capsule().fill(Color(white: 0.45)).frame(width: proxy.size.width * controller.progress)
            }
        }
        .frame(width: 420, height: 4)
        .padding(.top, 22)
    }

    private func result(_ colour: SampledColor) -> some View {
        VStack(spacing: 16) {
            Text(colour.hex)
                .font(.system(size: 64, weight: .semibold))
                .tracking(-1)
                .textSelection(.enabled)
            HStack(spacing: 10) {
                copyButton("HEX", colour.hex)
                copyButton("RGB", colour.rgb)
                copyButton("OKLCH", colour.oklch)
            }
            Group {
                if let copied = controller.copiedText {
                    Text("Copied \(copied)")
                } else {
                    Text("Hold up the next thing")
                }
            }
            .font(.system(size: 17, weight: .medium))
            .opacity(0.8)
            Text(controller.isCalibrated
                 ? String(localized: "An estimate, measured against this Mac's white. Saved to Your colours.")
                 : String(localized: "An estimate. This Mac isn't calibrated yet, so it may read a little warm or cool. Saved to Your colours."))
                .font(.system(size: 13))
                .opacity(0.6)
            if controller.sessionEntries.count > 1 {
                HStack(spacing: 8) {
                    ForEach(controller.sessionEntries.prefix(10)) { entry in
                        Circle()
                            .fill(entry.colour.swiftUIColor)
                            .overlay(Circle().stroke(ink.opacity(0.35), lineWidth: 1))
                            .frame(width: 18, height: 18)
                            .help(entry.colour.hex)
                    }
                }
                .padding(.top, 4)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func copyButton(_ label: String, _ value: String) -> some View {
        Button {
            controller.copy(value)
        } label: {
            HStack(spacing: 6) {
                Text(label).font(.system(size: 11, weight: .semibold, design: .monospaced)).opacity(0.65)
                Text(value).font(.system(size: 14, weight: .medium, design: .monospaced))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(ink.opacity(0.1)))
            .overlay(Capsule().stroke(ink.opacity(0.2), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Copy \(value)"))
    }

    // MARK: Bottom bar

    @ViewBuilder
    private var bottomBar: some View {
        switch controller.phase {
        case .notice, .scanning, .pouring, .holding:
            Color.clear.frame(height: 24)
        case .watching, .unavailable:
            HStack(spacing: 22) {
                keyButton("esc", String(localized: "Close")) { controller.close() }
                if case .watching = controller.phase {
                    keyButton("space", String(localized: "Read now")) { controller.measureNow() }
                    keyButton("W", controller.mode == .calibrate ? String(localized: "Cancel white") : String(localized: "Calibrate white")) {
                        controller.beginCalibration()
                    }
                    keyButton(nil, String(localized: "Your colours")) { controller.showYourColours() }
                }
                Spacer()
                Text(calibrationNote)
                    .font(.system(size: 11, design: .monospaced))
                    .opacity(0.6)
            }
            .font(.system(size: 13))
        }
    }

    private func keyButton(_ key: String?, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let key {
                    Text(key).font(.system(size: 12, weight: .semibold, design: .monospaced))
                }
                Text(title).opacity(0.75)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var calibrationNote: String {
        controller.isCalibrated
            ? String(localized: "Camera off · readings are estimates · calibrated on this Mac")
            : String(localized: "Camera off · readings are estimates · not calibrated on this Mac (\(ColourReaderCalibration.modelName))")
    }

    // MARK: Ink

    private var ink: Color {
        switch controller.phase {
        case .notice, .unavailable:
            return .white
        case .watching, .holding:
            if let chip = controller.chip {
                return ColourReaderMath.prefersDarkText(on: chip) ? Color(white: 0.08) : Color(white: 0.97)
            }
            return Color(white: 0.08)
        case .scanning, .pouring:
            return Color(white: 0.08)
        }
    }
}

/// The colour filling the screen from the notch, or fading in with Reduce Motion.
private struct PourView: View {
    let colour: SampledColor
    let size: CGSize
    let duration: TimeInterval
    let reduceMotion: Bool

    @State private var filled = false

    var body: some View {
        let radius = hypot(size.width / 2, size.height) * 1.05
        ZStack(alignment: .top) {
            if reduceMotion {
                colour.swiftUIColor.opacity(filled ? 1 : 0)
            } else {
                Circle()
                    .fill(colour.swiftUIColor)
                    .frame(width: radius * 2, height: radius * 2)
                    .scaleEffect(filled ? 1 : 0.02, anchor: .center)
                    .position(x: size.width / 2, y: 0)
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear {
            withAnimation(.easeInOut(duration: duration)) { filled = true }
        }
    }
}

extension SampledColor {
    var swiftUIColor: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
}
