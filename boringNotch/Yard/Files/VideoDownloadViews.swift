//
//  VideoDownloadViews.swift
//  Notchyard
//
//  The Shelf's video link tile, its download options, the closed-notch
//  progress and the settings section.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Defaults
import SwiftUI

struct VideoDownloadActivityLeading: View {
    @ObservedObject private var center = VideoDownloadCenter.shared
    let context: LiveActivityViewContext

    private var itemSize: CGFloat { max(0, context.height - 12) }

    var body: some View {
        Image(systemName: "play.rectangle.fill")
            .font(.system(size: max(7, itemSize * 0.55), weight: .semibold))
            .foregroundStyle(Color.effectiveAccent)
            .frame(width: itemSize, height: itemSize)
            .accessibilityLabel(Text(center.jobs.first?.title ?? String(localized: "Video download")))
    }
}

struct VideoDownloadActivityTrailing: View {
    @ObservedObject private var center = VideoDownloadCenter.shared
    let context: LiveActivityViewContext

    private var itemSize: CGFloat { max(0, context.height - 12) }

    var body: some View {
        let status = VideoDownloadStatus.of(center.jobs)
        HStack(spacing: 5) {
            if case .running(let fraction) = status, let fraction {
                Text(fileActivityPercentText(fraction))
                    .font(.system(size: max(8, itemSize * 0.45), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
            }
            FileActivityProgressRing(status: status, size: max(8, itemSize * 0.7))
        }
        .frame(height: itemSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Video download"))
    }
}

enum VideoDownloadStatus {
    @MainActor
    static func of(_ jobs: [VideoDownloadCenter.Job]) -> FileActivityStatus {
        let running = jobs.filter { $0.state == .running }
        if !running.isEmpty {
            let fractions = running.map(\.fraction)
            return .running(fractions.contains { $0 == nil } ? nil : fractions.compactMap { $0 }.min())
        }
        if jobs.contains(where: { if case .failed = $0.state { true } else { false } }) { return .failed }
        return .finished
    }
}

/// Shown on the Shelf when video downloads are on and the clipboard holds a link.
struct VideoLinkTile: View {
    var compact: Bool = false

    @ObservedObject private var center = VideoDownloadCenter.shared
    @ObservedObject private var clipboard = ClipboardStore.shared
    @Default(.clipboardHistoryEnabled) private var historyEnabled
    @State private var showsOptions = false
    @State private var pastedLink: String?
    @State private var pasteFailed = false

    /// With clipboard history on, the newest copied link; otherwise the link is read
    /// from the clipboard only when the tile is clicked.
    private var historyLink: String? {
        historyEnabled ? VideoLinkOffer.link(in: clipboard.items) : nil
    }

    var body: some View {
        Button {
            if let link = historyLink ?? readClipboardLink() {
                pastedLink = link
                pasteFailed = false
                showsOptions = true
            } else {
                pasteFailed = true
            }
        } label: {
            tile
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showsOptions, arrowEdge: .bottom) {
            if let pastedLink {
                VideoDownloadOptions(link: pastedLink) { showsOptions = false }
            }
        }
        .onChange(of: showsOptions) { _, shown in
            shown ? SharingStateManager.shared.beginInteraction() : SharingStateManager.shared.endInteraction()
        }
        .help(pasteFailed ? String(localized: "Copy a video link first") : String(localized: "Download the video from the copied link"))
    }

    private func readClipboardLink() -> String? {
        let pasteboard = NSPasteboard.general
        let text = pasteboard.string(forType: .URL) ?? pasteboard.string(forType: .string)
        return text.flatMap { VideoLinkValidator.validate($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private var tile: some View {
        let status: FileActivityStatus? = center.jobs.isEmpty ? nil : VideoDownloadStatus.of(center.jobs)
        return ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.20)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(historyLink != nil ? Color.effectiveAccent.opacity(0.6) : Color.white.opacity(0.1), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10]))
                )
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(Color.white.opacity(0.09)).frame(width: compact ? 40 : 55, height: compact ? 40 : 55)
                    if let status {
                        FileActivityProgressRing(status: status, size: compact ? 24 : 32)
                    } else {
                        Image(systemName: "play.rectangle.on.rectangle")
                            .font(.system(size: compact ? 17 : 22, weight: .semibold))
                            .foregroundStyle(historyLink != nil ? Color.effectiveAccent : Color.gray)
                    }
                }
                Text(label(status))
                    .font(.system(compact ? .caption : .headline, design: .rounded))
                    .foregroundColor(.white.opacity(0.8))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(compact ? 6 : 18)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    private func label(_ status: FileActivityStatus?) -> String {
        switch status {
        case .running(let fraction?): fileActivityPercentText(fraction)
        case .running(nil): String(localized: "Working")
        case .failed: String(localized: "Failed")
        case .finished: String(localized: "Done")
        case nil: String(localized: "Video")
        }
    }
}

/// Quality and optional trim for one link.
struct VideoDownloadOptions: View {
    let link: String
    let onDone: () -> Void

    @State private var quality: VideoQuality = .automatic
    @State private var trims = false
    @State private var startText = "0:00"
    @State private var endText = ""
    @State private var title: String?
    @State private var duration: Double?
    @State private var infoError: String?
    @State private var lookingUp = true

    private var trim: VideoTrim? {
        guard trims else { return VideoTrim(start: 0, end: 0) }
        guard let start = VideoTimeText.seconds(startText), let end = VideoTimeText.seconds(endText) else { return nil }
        return VideoTrim.validate(start: start, end: end)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title ?? URL(string: link)?.host ?? link)
                .font(.headline)
                .lineLimit(2)
            Text(link)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if lookingUp {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Looking up the video…").font(.caption).foregroundStyle(.secondary)
                }
            } else if let infoError {
                Text(infoError).font(.caption).foregroundStyle(.orange).lineLimit(3)
            }
            Picker("Quality", selection: $quality) {
                ForEach(VideoQuality.allCases) { Text($0.displayName).tag($0) }
            }
            Toggle("Only part of it", isOn: $trims)
            if trims {
                HStack {
                    TextField("Start", text: $startText).frame(width: 70)
                    Text("to")
                    TextField("End", text: $endText).frame(width: 70)
                    if let duration { Text("of \(VideoTimeText.string(duration))").foregroundStyle(.secondary) }
                }
                .textFieldStyle(.roundedBorder)
                .font(.callout)
                if trim == nil {
                    Text("Use minutes:seconds, with the end after the start.").font(.caption).foregroundStyle(.orange)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", action: onDone)
                Button("Download") {
                    guard let trim else { return }
                    VideoDownloadCenter.shared.start(link: link, title: title, quality: quality, trim: trim)
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trim == nil)
            }
        }
        .padding(14)
        .frame(width: 320)
        .task {
            let info = await XPCHelperClient.shared.videoInfo(link: link)
            title = info.title
            duration = info.durationSeconds
            infoError = info.error
            lookingUp = false
            if let duration, endText.isEmpty { endText = VideoTimeText.string(duration) }
        }
    }
}

/// `m:ss` / `h:mm:ss` ↔ seconds.
enum VideoTimeText {
    static func seconds(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for (index, part) in parts.enumerated() {
            guard let value = Double(part), value >= 0, value.isFinite else { return nil }
            if index > 0, value >= 60 { return nil }
            total = total * 60 + value
        }
        return total
    }

    static func string(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded()))
        let hours = whole / 3600, minutes = (whole % 3600) / 60, secs = whole % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }
}

/// Settings → Shelf: the switch, what it downloads and from where, and the tools.
struct VideoDownloadsSettingsSection: View {
    @Default(.videoDownloadsEnabled) private var enabled
    @ObservedObject private var tools = VideoToolsManager.shared

    var body: some View {
        Section {
            Defaults.Toggle(key: .videoDownloadsEnabled) {
                Text("Download videos from copied links")
            }
            .settingsSearchAnchor(ShelfSettingsView.SearchKey.videoDownloads)
            .onChange(of: enabled) { _, on in
                if !on { VideoDownloadCenter.shared.cancelAll() }
            }
            if enabled {
                LabeledContent("Tools") {
                    HStack {
                        if tools.isBusy { ProgressView().controlSize(.small) }
                        if let manifest = tools.manifest {
                            Text("yt-dlp \(manifest.ytDlpVersion), ffmpeg \(manifest.ffmpegBuild)")
                                .foregroundStyle(.secondary)
                            Button("Update") { tools.update() }.disabled(tools.isBusy)
                            Button("Remove") { tools.remove() }.disabled(tools.isBusy)
                        } else {
                            Text("Not installed").foregroundStyle(.secondary)
                            Button("Install") { tools.install() }.disabled(tools.isBusy)
                        }
                    }
                }
                if let error = tools.lastError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
        } header: {
            Text("Video links")
        } footer: {
            Text("Off by default. When on, the Shelf offers to download the video behind a copied link, with automatic quality and optional trimming. Installing downloads two tools, yt-dlp from github.com (served by objects.githubusercontent.com and release-assets.githubusercontent.com) and ffmpeg from ffmpeg.martin-riedl.de, into the app's own folder. They run outside the app sandbox through the app's helper, each confined so it can only reach the network, its own folder and the download folder. yt-dlp is checked against its release key's signature and checksum, ffmpeg against its checksum and its developer's Apple signature, before the first run and after every update. Remove deletes them.")
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .font(.caption)
        }
    }
}
