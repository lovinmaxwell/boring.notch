//
//  FullscreenMediaDetection.swift
//  boringNotch
//
//  Created by Richard Kunkli on 06/09/2024.
//

import AppKit
import Combine
import Defaults
import MacroVisionKit

@MainActor
final class FullscreenMediaDetector: ObservableObject {
    static let shared = FullscreenMediaDetector()

    @Published var fullscreenStatus: [String: Bool] = [:]
    /// Screens whose active space is a full-screen space, whatever app owns it and
    /// whatever the hide option says.
    @Published private(set) var fullScreenSpaceScreens: Set<String> = []

    private var monitorTask: Task<Void, Never>?
    private var lastSpaces: [MacroVisionKit.FullScreenMonitor.SpaceInfo] = []
    private var cancellables = Set<AnyCancellable>()

    private init() {
        startMonitoring()
        observeInputs()
    }

    deinit {
        monitorTask?.cancel()
    }

    private func startMonitoring() {
        monitorTask = Task { @MainActor in
            let stream = await FullScreenMonitor.shared.spaceChanges()
            for await spaces in stream {
                lastSpaces = spaces
                fullScreenSpaceScreens = Set(spaces.compactMap(\.screenUUID))
                updateStatus(with: spaces)
            }
        }
    }

    // The status also depends on the now-playing source, the hide option and the
    // frontmost app's presentation options, so recompute when any of them changes,
    // not only on space changes.
    private func observeInputs() {
        let sourceChanged = MusicManager.shared.$bundleIdentifier
            .removeDuplicates()
            .map { _ in () }
        let optionChanged = Defaults.publisher(.hideNotchOption)
            .map { _ in () }
        // Key-value observable across processes: it tracks the active app's options.
        let presentationChanged = NSApp.publisher(for: \.currentSystemPresentationOptions)
            .map { $0.contains(.hideMenuBar) }
            .removeDuplicates()
            .map { _ in () }

        sourceChanged.merge(with: optionChanged, presentationChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                guard let self else { return }
                self.updateStatus(with: self.lastSpaces)
            }
            .store(in: &cancellables)
    }

    private func updateStatus(with spaces: [MacroVisionKit.FullScreenMonitor.SpaceInfo]) {
        var newStatus: [String: Bool] = [:]

        for space in spaces {
            if let uuid = space.screenUUID {
                let shouldDetect: Bool
                if Defaults[.hideNotchOption] == .nowPlayingOnly, let musicSourceBundle = MusicManager.shared.bundleIdentifier {
                    shouldDetect = space.runningApps.contains(musicSourceBundle)
                } else {
                    shouldDetect = true
                }
                newStatus[uuid] = shouldDetect
            }
        }

        // Full-screen Quick Look, slideshows and similar presentations cover the screen
        // without a full-screen space; the frontmost app hides the menu bar instead, on
        // every display.
        if NSApp.currentSystemPresentationOptions.contains(.hideMenuBar) {
            let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            let shouldDetect: Bool
            if Defaults[.hideNotchOption] == .nowPlayingOnly, let musicSourceBundle = MusicManager.shared.bundleIdentifier {
                shouldDetect = frontmost == musicSourceBundle
            } else {
                shouldDetect = true
            }
            if shouldDetect {
                for uuid in NSScreen.screens.compactMap(\.displayUUID) {
                    newStatus[uuid] = true
                }
            }
        }

        self.fullscreenStatus = newStatus
    }
}
