//
//  ConvertDropView.swift
//  Notchyard
//
//  The Convert target beside the Shelf's share target: drop files on it, pick
//  a format, and the converted files land on the Shelf.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Defaults
import SwiftUI
import UniformTypeIdentifiers

/// Pops up the formats the dropped files share and starts the conversion.
@MainActor
final class FileConversionMenu: NSObject {
    /// NSMenuItem holds its target weakly; the open menu keeps its handler here.
    private static var current: FileConversionMenu?

    private let urls: [URL]

    private init(urls: [URL]) {
        self.urls = urls
    }

    /// Shows the menu at `point` in `view`, or beside the pointer when there is no view.
    /// Returns false when the files have no common format.
    @discardableResult
    static func present(for urls: [URL], in view: NSView?, at point: NSPoint? = nil) -> Bool {
        let targets = FileConversionCenter.shared.targets(for: urls)
        guard !targets.isEmpty else {
            NSSound.beep()
            return false
        }
        let handler = FileConversionMenu(urls: urls)
        current = handler
        let menu = handler.makeMenu(targets: targets)
        SharingStateManager.shared.beginInteraction()
        if let view, view.window != nil {
            menu.popUp(positioning: nil, at: point ?? NSPoint(x: 0, y: view.bounds.height), in: view)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        SharingStateManager.shared.endInteraction()
        // Menu actions are delivered before popUp returns.
        current = nil
        return true
    }

    private func makeMenu(targets: [FileConversionTarget]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let title = urls.count == 1
            ? String(localized: "Convert “\(urls[0].lastPathComponent)” to")
            : String(localized: "Convert \(urls.count) files to")
        menu.addItem(NSMenuItem.sectionHeader(title: title))
        var lastGroup: FileConversionTarget.Group?
        for target in targets {
            if let lastGroup, lastGroup != target.group {
                menu.addItem(.separator())
            }
            lastGroup = target.group
            let item = NSMenuItem(title: Self.menuTitle(for: target), action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = target.rawValue
            if target == .mp3 {
                item.action = nil
                item.submenu = makeBitrateMenu()
            }
            menu.addItem(item)
        }
        return menu
    }

    private func makeBitrateMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for bitrate in MP3Bitrate.allCases {
            let title = bitrate == .standard
                ? String(localized: "\(bitrate.displayName) (standard)")
                : bitrate.displayName
            let item = NSMenuItem(title: title, action: #selector(chooseMP3(_:)), keyEquivalent: "")
            item.target = self
            item.tag = bitrate.rawValue
            menu.addItem(item)
        }
        return menu
    }

    static func menuTitle(for target: FileConversionTarget) -> String {
        switch target {
        case .gif: String(localized: "GIF (animated)")
        case .m4a, .wav, .aiff, .mp3: String(localized: "\(target.displayName) (sound only)")
        default: target.displayName
        }
    }

    @objc private func chooseMP3(_ sender: NSMenuItem) {
        guard let bitrate = MP3Bitrate(rawValue: sender.tag) else { return }
        FileConversionCenter.shared.convert(urls, to: .mp3, mp3Bitrate: bitrate)
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let target = FileConversionTarget(rawValue: raw) else { return }
        FileConversionCenter.shared.convert(urls, to: target)
    }
}

struct ConvertDropView: View {
    let dropInteraction: DropInteractionState
    var compact: Bool = false

    @ObservedObject private var center = FileConversionCenter.shared
    @State private var hostView: NSView?

    private var isTargeted: Bool { dropInteraction.convertDropTargeting }

    private var status: FileActivityStatus? {
        if !center.runningJobs.isEmpty { return .running(center.overallProgress) }
        if center.jobs.contains(where: { if case .failed = $0.state { true } else { false } }) { return .failed }
        if !center.jobs.isEmpty { return .finished }
        return nil
    }

    private var failureMessage: String? {
        for job in center.jobs.reversed() {
            if case .failed(let message) = job.state { return message }
        }
        return nil
    }

    var body: some View {
        @Bindable var interaction = dropInteraction

        tile
            .background(ConvertHostView(view: $hostView))
            .onDrop(of: [.fileURL], isTargeted: $interaction.convertDropTargeting) { providers in
                interaction.dropEvent = true
                Task { await handleDrop(providers) }
                return true
            }
            .help(failureMessage ?? String(localized: "Drop files here to convert them"))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Convert"))
            .accessibilityHint(Text("Drop files here to convert them"))
    }

    private var tile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(
                    colors: [Color.black.opacity(0.35), Color.black.opacity(0.20)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            isTargeted ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.1),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
                        )
                )
                .shadow(color: Color.black.opacity(0.6), radius: 6, x: 0, y: 2)

            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(isTargeted ? 0.11 : 0.09))
                        .frame(width: compact ? 40 : 55, height: compact ? 40 : 55)
                    if let status {
                        FileActivityProgressRing(status: status, size: compact ? 24 : 32)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: compact ? 18 : 24, weight: .semibold))
                            .foregroundStyle(isTargeted ? Color.accentColor : Color.gray)
                            .scaleEffect(isTargeted ? 1.06 : 1)
                            .animation(.spring(response: 0.36, dampingFraction: 0.7), value: isTargeted)
                    }
                }
                Text(label)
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

    private var label: String {
        switch status {
        case .running(let fraction): fileActivityPercentText(fraction)
        case .failed: String(localized: "Failed")
        case .finished: String(localized: "Done")
        case nil: String(localized: "Convert")
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) async {
        var urls: [URL] = []
        for provider in providers {
            if let url = await provider.extractFileURL() { urls.append(url) }
        }
        guard !urls.isEmpty else { return }
        // The drop has to finish before a menu can track the pointer.
        try? await Task.sleep(for: .milliseconds(50))
        FileConversionMenu.present(for: urls, in: hostView)
    }
}

private struct ConvertHostView: NSViewRepresentable {
    @Binding var view: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { self.view = view }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
