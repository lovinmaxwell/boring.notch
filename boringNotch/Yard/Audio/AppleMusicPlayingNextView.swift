//
//  AppleMusicPlayingNextView.swift
//  Notchyard
//
//  Apple Music's "Playing Next" list in the player. The helper reads it from the Music window
//  through Accessibility, only while this list is on screen and the setting is on.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Combine
import Defaults
import SwiftUI

extension XPCHelperClient {
    /// Reads the song titles and artists in Music's "Playing Next" panel.
    func readMusicPlayingNext() async -> MusicPlayingNextReading {
        do {
            let service = ensureRemoteService()
            let data: Data = try await service.withContinuation { service, continuation in
                service.readMusicPlayingNext { continuation.resume(returning: $0) }
            }
            return (try? JSONDecoder().decode(MusicPlayingNextReading.self, from: data))
                ?? MusicPlayingNextReading(status: .unreadable)
        } catch {
            return MusicPlayingNextReading(status: .unreadable)
        }
    }

    /// Opens the "Playing Next" panel in the Music window.
    func showMusicPlayingNext() async -> Bool {
        do {
            let service = ensureRemoteService()
            return try await service.withContinuation { service, continuation in
                service.showMusicPlayingNext { continuation.resume(returning: $0) }
            }
        } catch {
            return false
        }
    }
}

@MainActor
final class AppleMusicPlayingNextModel: ObservableObject {
    static let shared = AppleMusicPlayingNextModel()

    @Published private(set) var reading: MusicPlayingNextReading?
    @Published private(set) var isLoading = false

    private var pollTask: Task<Void, Never>?
    private var trackObserver: AnyCancellable?
    private static let refreshInterval: Duration = .seconds(4)

    /// The songs after the current one.
    var upcoming: [MusicPlayingNextItem] {
        guard let reading, reading.status == .ok else { return [] }
        let music = MusicManager.shared
        return MusicPlayingNextFilter.upcoming(reading.items, currentTitle: music.songTitle, currentArtist: music.artistName)
    }

    /// Reads now and every few seconds until `stop()`; also re-reads on track change.
    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
        trackObserver = MusicManager.shared.$songTitle
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        trackObserver = nil
    }

    func refresh() async {
        guard Defaults[.appleMusicPlayingNextEnabled] else {
            stop()
            return
        }
        isLoading = reading == nil
        let result = await XPCHelperClient.shared.readMusicPlayingNext()
        isLoading = false
        if result != reading { reading = result }
    }

    func showPanelInMusic() async {
        _ = await XPCHelperClient.shared.showMusicPlayingNext()
        try? await Task.sleep(for: .milliseconds(500))
        await refresh()
    }

    func requestAccessibility() async {
        _ = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
        await refresh()
    }
}

struct AppleMusicPlayingNextPanel: View {
    @ObservedObject private var model = AppleMusicPlayingNextModel.shared
    @ObservedObject private var music = MusicManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Playing Next", comment: "Title of the Apple Music up-next list")
                .font(.headline)
                .foregroundStyle(.white)
            AppleMusicPlayingNextContent(
                reading: model.reading,
                upcoming: model.upcoming,
                isLoading: model.isLoading,
                onShowPanel: { Task { await model.showPanelInMusic() } },
                onAllowAccessibility: { Task { await model.requestAccessibility() } }
            )
        }
        .frame(width: 280)
        .padding(12)
        .background(AppVolumeMixerStyle.background)
        .colorScheme(.dark)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}

/// The list or the reason it can't be shown. Separate from the model so it can be previewed.
struct AppleMusicPlayingNextContent: View {
    let reading: MusicPlayingNextReading?
    let upcoming: [MusicPlayingNextItem]
    let isLoading: Bool
    let onShowPanel: () -> Void
    let onAllowAccessibility: () -> Void

    var body: some View {
        Group {
            if let reading {
                switch reading.status {
                case .ok:
                    if upcoming.isEmpty {
                        message(String(localized: "Nothing is queued in Music.", comment: "Apple Music up-next list is empty"))
                    } else {
                        list
                    }
                case .notRunning:
                    message(String(localized: "Music isn't running.", comment: "Apple Music up-next list"))
                case .noAccessibility:
                    message(String(localized: "Reading Music's list needs Accessibility access for Notchyard.", comment: "Apple Music up-next list"))
                    Button(String(localized: "Allow Accessibility"), action: onAllowAccessibility)
                        .controlSize(.small)
                case .noWindow:
                    message(String(localized: "Open the Music window to show its Playing Next list here.", comment: "Apple Music up-next list"))
                case .listHidden:
                    message(String(localized: "Music's Playing Next panel is closed. The list is read from that panel.", comment: "Apple Music up-next list"))
                    Button(String(localized: "Open Playing Next in Music", comment: "Button that opens the panel in the Music app"), action: onShowPanel)
                        .controlSize(.small)
                case .unreadable:
                    message(String(localized: "Couldn't read the list from Music. A Music update may have changed it.", comment: "Apple Music up-next list"))
                }
            } else if isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(upcoming.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if !item.artist.isEmpty {
                            Text(item.artist)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
            }
        }
        .frame(maxHeight: 220)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.white.opacity(0.65))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The queue control while Apple Music is playing.
struct AppleMusicPlayingNextControlButton: View {
    @EnvironmentObject var vm: BoringViewModel
    @State private var showPanel = false

    var body: some View {
        HoverButton(icon: "line.3.horizontal", isActive: showPanel) {
            showPanel.toggle()
        }
        .popover(isPresented: $showPanel, arrowEdge: .bottom) {
            AppleMusicPlayingNextPanel()
                .presentationBackground(AppVolumeMixerStyle.background)
                .popoverOutsideClickDismiss(isPresented: $showPanel)
        }
        .onChange(of: showPanel) { _, isPresented in
            vm.isPopoverActive = isPresented
        }
        .onDisappear {
            if showPanel { vm.isPopoverActive = false }
        }
    }
}
