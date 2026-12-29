//
//  FileActivityViews.swift
//  Notchyard
//
//  Closed-notch wings for file work: conversions and downloads.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// What a file activity's trailing wing shows.
enum FileActivityStatus: Equatable {
    /// Fraction 0…1, or nil when the size is unknown.
    case running(Double?)
    case finished
    case failed
}

/// A small ring that fills with progress, spins when the total is unknown,
/// and turns into a tick or a warning sign at the end.
struct FileActivityProgressRing: View {
    let status: FileActivityStatus
    let size: CGFloat

    @State private var spin = false

    var body: some View {
        ZStack {
            switch status {
            case .running(let fraction):
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: max(2, size * 0.14))
                Circle()
                    .trim(from: 0, to: fraction.map { max(0.03, min(1, $0)) } ?? 0.25)
                    .stroke(Color.effectiveAccent, style: StrokeStyle(lineWidth: max(2, size * 0.14), lineCap: .round))
                    .rotationEffect(.degrees(fraction == nil && spin ? 270 : -90))
                    .animation(fraction == nil ? .linear(duration: 1).repeatForever(autoreverses: false) : .smooth, value: spin)
                    .animation(.smooth, value: fraction)
                    .onAppear { spin = true }
            case .finished:
                Image(systemName: "checkmark.circle.fill")
                    .resizable()
                    .foregroundStyle(.green)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .resizable()
                    .foregroundStyle(.orange)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Percent text beside a ring; empty when the fraction is unknown.
func fileActivityPercentText(_ fraction: Double?) -> String {
    guard let fraction else { return "" }
    return "\(Int((min(1, max(0, fraction)) * 100).rounded(.down)))%"
}

struct FileConversionActivityLeading: View {
    @ObservedObject private var center = FileConversionCenter.shared
    let context: LiveActivityViewContext

    private var itemSize: CGFloat { max(0, context.height - 12) }

    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: max(7, itemSize * 0.55), weight: .semibold))
            .foregroundStyle(Color.effectiveAccent)
            .frame(width: itemSize, height: itemSize)
            .accessibilityLabel(Text(center.jobs.first?.title ?? String(localized: "Converting")))
    }
}

struct FileConversionActivityTrailing: View {
    @ObservedObject private var center = FileConversionCenter.shared
    let context: LiveActivityViewContext

    private var itemSize: CGFloat { max(0, context.height - 12) }

    private var status: FileActivityStatus {
        if !center.runningJobs.isEmpty { return .running(center.overallProgress) }
        if center.jobs.contains(where: { if case .failed = $0.state { true } else { false } }) { return .failed }
        return .finished
    }

    var body: some View {
        HStack(spacing: 5) {
            if case .running(let fraction) = status {
                Text(fileActivityPercentText(fraction))
                    .font(.system(size: max(8, itemSize * 0.45), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
                    .contentTransition(.numericText())
            }
            FileActivityProgressRing(status: status, size: max(8, itemSize * 0.7))
        }
        .frame(height: itemSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var accessibilityText: String {
        switch status {
        case .running(let fraction): String(localized: "Converting, \(fileActivityPercentText(fraction))")
        case .finished: String(localized: "Conversion finished; the result is on the Shelf")
        case .failed: String(localized: "Conversion failed")
        }
    }
}

// MARK: Downloads

struct DownloadsActivityLeading: View {
    @ObservedObject private var monitor = DownloadsMonitor.shared
    let context: LiveActivityViewContext

    private var itemSize: CGFloat { max(0, context.height - 12) }

    var body: some View {
        Image(systemName: monitor.running.isEmpty ? "arrow.down.circle.fill" : "arrow.down.circle")
            .font(.system(size: max(7, itemSize * 0.6), weight: .semibold))
            .foregroundStyle(Color.effectiveAccent)
            .frame(width: itemSize, height: itemSize)
            .accessibilityLabel(Text(monitor.running.first?.finalName ?? monitor.finished.first?.name ?? String(localized: "Download")))
    }
}

struct DownloadsActivityTrailing: View {
    @ObservedObject private var monitor = DownloadsMonitor.shared
    let context: LiveActivityViewContext

    private var itemSize: CGFloat { max(0, context.height - 12) }

    /// Several downloads: the slowest known fraction, so the ring never runs ahead of the last one.
    private var fraction: Double? {
        let fractions = monitor.running.map(\.fraction)
        guard !fractions.isEmpty, !fractions.contains(where: { $0 == nil }) else { return nil }
        return fractions.compactMap { $0 }.min()
    }

    private var label: String {
        if let fraction { return fileActivityPercentText(fraction) }
        let bytes = monitor.running.map(\.bytesSoFar).reduce(0, +)
        return bytes > 0 ? DownloadByteFormatter.string(bytes) : ""
    }

    var body: some View {
        HStack(spacing: 5) {
            if !monitor.running.isEmpty {
                if monitor.running.count > 1 {
                    Text("\(monitor.running.count)×")
                        .font(.system(size: max(8, itemSize * 0.42), weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Text(label)
                    .font(.system(size: max(8, itemSize * 0.45), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .fixedSize()
                FileActivityProgressRing(status: .running(fraction), size: max(8, itemSize * 0.7))
            } else {
                FileActivityProgressRing(status: .finished, size: max(8, itemSize * 0.7))
            }
        }
        .frame(height: itemSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(monitor.running.isEmpty
            ? String(localized: "Download finished")
            : String(localized: "Downloading, \(label)")))
    }
}

/// Open notch, right after a download finishes: open it, show it in Finder or put it on the Shelf.
struct DownloadFinishedCard: View {
    @ObservedObject private var monitor = DownloadsMonitor.shared
    let downloads: [DownloadsMonitor.Finished]

    var body: some View {
        HStack(spacing: 14) {
            if let first = downloads.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first.url.path))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text(downloads.count == 1 ? "Download finished" : "\(downloads.count) downloads finished")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                    Text(first.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    cardButton("Open", systemImage: "arrow.up.forward.app", primary: true) { monitor.open(first) }
                    cardButton("Show in Finder", systemImage: "folder") { monitor.reveal(first) }
                    cardButton("Add to Shelf", systemImage: "tray.and.arrow.down") { monitor.addToShelf(first) }
                    Button {
                        monitor.dismissAll()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss")
                    .accessibilityLabel(Text("Dismiss"))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cardButton(_ title: LocalizedStringKey, systemImage: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(primary ? Color.effectiveAccent : Color.white.opacity(0.12))
                )
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help(Text(title))
        .accessibilityLabel(Text(title))
    }
}
