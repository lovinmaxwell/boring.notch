//
//  PlayerVisualizerStyles.swift
//  Notchyard
//
//  Extra looks for the small player visualizer beside the album art: a pulsing ring and a
//  mirrored wave, next to the classic bars. They follow real-time audio when capture runs,
//  and otherwise move on their own while music plays.
//

import Defaults
import SwiftUI

enum PlayerVisualizerStyle: String, CaseIterable, Identifiable, Defaults.Serializable {
    case bars
    case circle
    case wave

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .bars: String(localized: "Bars")
        case .circle: String(localized: "Ring")
        case .wave: String(localized: "Wave")
        }
    }
}

extension Defaults.Keys {
    /// Look of the small visualizer beside the album art.
    static let playerVisualizerStyle = Key<PlayerVisualizerStyle>("playerVisualizerStyle", default: .bars)
}

enum PlayerVisualizerGeometry {
    /// Levels (0…1) to draw: the captured bands when there are any, a gentle made-up motion
    /// while playing without capture, and flat when paused.
    static func levels(captured: [Float]?, isPlaying: Bool, time: Double, count: Int) -> [CGFloat] {
        guard count > 0 else { return [] }
        guard isPlaying else { return Array(repeating: 0, count: count) }
        if let captured, captured.count == count {
            return captured.map { CGFloat(min(1, max(0, $0))) }
        }
        return (0..<count).map { index in
            let i = Double(index)
            let slow = sin(time * (1.7 + 0.31 * i) + i * 1.3)
            let fast = sin(time * (3.1 + 0.17 * i) + i * 0.7)
            return CGFloat(0.45 + 0.3 * slow + 0.15 * fast).clamped(to: 0...1)
        }
    }

    /// Points of a closed ring whose radius swells with the levels. The levels go once round
    /// each half, mirrored, so the ring stays balanced left and right.
    static func ringPoints(levels: [CGFloat], in rect: CGRect, pointsPerLevel: Int = 4) -> [CGPoint] {
        guard !levels.isEmpty, rect.width > 0, rect.height > 0 else { return [] }
        let half = min(rect.width, rect.height) / 2
        let base = half * 0.5
        let swing = half - base
        let mirrored = levels + levels.reversed()
        let total = mirrored.count * max(1, pointsPerLevel)
        return (0..<total).map { step in
            let position = Double(step) / Double(total) * Double(mirrored.count)
            let level = sample(mirrored, at: position, wrapping: true)
            let angle = Double(step) / Double(total) * 2 * .pi - .pi / 2
            let radius = base + swing * level
            return CGPoint(x: rect.midX + radius * cos(angle), y: rect.midY + radius * sin(angle))
        }
    }

    /// The upper edge of a wave mirrored about the middle line, left to right; the lower edge
    /// is the same points reflected.
    static func wavePoints(levels: [CGFloat], in rect: CGRect, samples: Int = 24) -> [CGPoint] {
        guard !levels.isEmpty, rect.width > 0, rect.height > 0, samples > 1 else { return [] }
        let minimum: CGFloat = 0.06
        return (0..<samples).map { step in
            let u = Double(step) / Double(samples - 1)
            // Taper to the ends so the wave closes at both sides.
            let envelope = CGFloat(sin(u * .pi))
            let level = sample(levels, at: u * Double(levels.count - 1), wrapping: false)
            let amplitude = rect.height / 2 * max(minimum, level * envelope)
            return CGPoint(x: rect.minX + CGFloat(u) * rect.width, y: rect.midY - amplitude)
        }
    }

    /// Cosine interpolation between neighbouring levels.
    private static func sample(_ values: [CGFloat], at position: Double, wrapping: Bool) -> CGFloat {
        guard values.count > 1 else { return values.first ?? 0 }
        let count = values.count
        let lower = Int(position.rounded(.down))
        let t = CGFloat((1 - cos((position - Double(lower)) * .pi)) / 2)
        func value(_ index: Int) -> CGFloat {
            wrapping ? values[((index % count) + count) % count] : values[min(max(index, 0), count - 1)]
        }
        return value(lower) * (1 - t) + value(lower + 1) * t
    }

    /// A smooth path through `points` (midpoint quadratic curves).
    static func smoothPath(_ points: [CGPoint], closed: Bool) -> Path {
        var path = Path()
        guard points.count > 2 else {
            if let first = points.first {
                path.move(to: first)
                points.dropFirst().forEach { path.addLine(to: $0) }
            }
            return path
        }
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        if closed {
            path.move(to: mid(points[points.count - 1], points[0]))
            for i in points.indices {
                path.addQuadCurve(to: mid(points[i], points[(i + 1) % points.count]), control: points[i])
            }
            path.closeSubpath()
        } else {
            path.move(to: points[0])
            for i in 1..<points.count {
                path.addQuadCurve(to: mid(points[i - 1], points[i]), control: points[i - 1])
            }
            path.addLine(to: points[points.count - 1])
        }
        return path
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(range.upperBound, Swift.max(range.lowerBound, self)) }
}

/// The ring and wave looks of the player visualizer.
struct PlayerShapeVisualizer: View {
    let style: PlayerVisualizerStyle
    let isPlaying: Bool
    let tintColor: Color
    @Default(.realtimeAudioWaveform) private var realtimeEnabled
    @ObservedObject private var audioCapture = AudioCaptureManager.shared

    var body: some View {
        let live = realtimeEnabled && audioCapture.isCapturing
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
            Canvas { context, size in
                let levels = PlayerVisualizerGeometry.levels(
                    captured: live ? AudioCaptureManager.shared.latestLevelsSnapshot() : nil,
                    isPlaying: isPlaying,
                    time: timeline.date.timeIntervalSinceReferenceDate,
                    count: AudioCaptureManager.barCount
                )
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
                let gradient = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [tintColor.opacity(0.6), tintColor]),
                    startPoint: CGPoint(x: rect.midX, y: rect.maxY),
                    endPoint: CGPoint(x: rect.midX, y: rect.minY)
                )
                switch style {
                case .circle:
                    let ring = PlayerVisualizerGeometry.smoothPath(
                        PlayerVisualizerGeometry.ringPoints(levels: levels, in: rect), closed: true)
                    context.stroke(ring, with: gradient, lineWidth: 1.5)
                    let core = min(rect.width, rect.height) * 0.18
                    context.fill(
                        Path(ellipseIn: CGRect(x: rect.midX - core / 2, y: rect.midY - core / 2, width: core, height: core)),
                        with: .color(tintColor))
                case .wave:
                    let top = PlayerVisualizerGeometry.wavePoints(levels: levels, in: rect)
                    let bottom = top.reversed().map { CGPoint(x: $0.x, y: 2 * rect.midY - $0.y) }
                    context.fill(PlayerVisualizerGeometry.smoothPath(top + bottom, closed: true), with: gradient)
                case .bars:
                    break
                }
            }
        }
        .animation(.easeOut(duration: 0.3), value: isPlaying)
    }
}
