//
//  UserFocusSounds.swift
//  Notchyard
//
//  Focus sounds from the user's own audio files, as an alternative to the generated noise.
//  Files are kept through read-only security-scoped bookmarks and played in a loop.
//

import AVFoundation
import AppKit
import Defaults
import UniformTypeIdentifiers

@MainActor
final class UserFocusSounds: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = UserFocusSounds()

    @Published private(set) var isPlaying = false
    @Published private(set) var fileNames: [String] = []

    private var player: AVAudioPlayer?
    private var accessedURL: URL?
    private var index = 0

    override private init() {
        super.init()
        fileNames = resolvedURLs().map(\.lastPathComponent)
    }

    var hasFiles: Bool { !fileNames.isEmpty }

    /// Asks for audio files to use as focus sounds (replacing the previous choice).
    @discardableResult
    func chooseFiles() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose audio files to play as focus sounds. They play in order and repeat.")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return false }
        let bookmarks = panel.urls.compactMap {
            try? $0.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        Defaults[.focusSoundUserFiles] = bookmarks
        fileNames = resolvedURLs().map(\.lastPathComponent)
        index = 0
        return !bookmarks.isEmpty
    }

    func removeFiles() {
        stop()
        Defaults[.focusSoundUserFiles] = []
        fileNames = []
    }

    func play(volume: Double) {
        let urls = resolvedURLs()
        guard !urls.isEmpty else { return }
        playFile(at: index % urls.count, in: urls, volume: volume)
    }

    func setVolume(_ volume: Double) {
        player?.volume = Float(volume)
    }

    func stop() {
        player?.stop()
        player = nil
        endAccess()
        isPlaying = false
    }

    private func playFile(at position: Int, in urls: [URL], volume: Double) {
        player?.stop()
        endAccess()
        // Skip files that went missing or cannot be read, trying each once.
        for offset in 0..<urls.count {
            let candidate = (position + offset) % urls.count
            let url = urls[candidate]
            let accessing = url.startAccessingSecurityScopedResource()
            if let newPlayer = try? AVAudioPlayer(contentsOf: url) {
                if accessing { accessedURL = url }
                newPlayer.delegate = self
                newPlayer.volume = Float(volume)
                // A single file loops by itself; several play one after another.
                newPlayer.numberOfLoops = urls.count == 1 ? -1 : 0
                newPlayer.play()
                player = newPlayer
                index = candidate
                isPlaying = true
                return
            }
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        isPlaying = false
    }

    private func endAccess() {
        accessedURL?.stopAccessingSecurityScopedResource()
        accessedURL = nil
    }

    private func resolvedURLs() -> [URL] {
        Defaults[.focusSoundUserFiles].compactMap { bookmark in
            var stale = false
            return try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.player === player else { return }
            let urls = self.resolvedURLs()
            guard !urls.isEmpty else { return self.stop() }
            self.playFile(at: (self.index + 1) % urls.count, in: urls, volume: Double(player.volume))
        }
    }
}

extension Defaults.Keys {
    /// Read-only bookmarks of the user's own focus sound files.
    static let focusSoundUserFiles = Key<[Data]>("focusSoundUserFiles", default: [])
}
