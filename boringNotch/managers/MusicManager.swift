//
//  MusicManager.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 03/08/24.
//
import AppKit
import Combine
import Defaults
import SwiftUI

let defaultImage: NSImage = .init(
    systemSymbolName: "heart.fill",
    accessibilityDescription: "Album Art"
)!

struct NowPlayingFallbackNotice: Identifiable, Equatable {
    let id = UUID()
    let fallbackSource: MediaControllerType
    let failure: NowPlayingFailure

    var title: LocalizedStringResource {
        switch failure {
        case .setup:
            LocalizedStringResource(
                "Now Playing components unavailable",
                comment: "Title of the passive notice shown when required Now Playing components cannot be used."
            )
        case .probe:
            LocalizedStringResource(
                "Could not verify Now Playing",
                comment: "Title of the passive notice shown when the Now Playing availability probe fails."
            )
        case .runtime:
            LocalizedStringResource(
                "Now Playing connection lost",
                comment: "Title of the passive notice shown when an active Now Playing stream fails."
            )
        }
    }

    var subtitle: LocalizedStringResource {
        if failure == .setup {
            LocalizedStringResource(
                "Using \(fallbackSource.localizedString) instead",
                comment: "Now Playing setup failure notice. The placeholder is the fallback music source name."
            )
        } else {
            LocalizedStringResource(
                "Using \(fallbackSource.localizedString) temporarily",
                comment: "Temporary Now Playing fallback notice. The placeholder is the fallback music source name."
            )
        }
    }
}

@MainActor
final class MusicManager: ObservableObject {
    // MARK: - Properties
    static let shared = MusicManager()
    private static let noticeDuration: Duration = .seconds(6)
    private static let runtimeRecoveryDelay: Duration = .seconds(1)
    private static let playingSettleInterval: TimeInterval = 0.2
    private static let maxRuntimeRecoveryDelay: Duration = .seconds(60)

    private var controllerCancellables = Set<AnyCancellable>()
    /// Kept apart from controllerCancellables, which is cleared on every controller switch.
    private var lyricsSettingCancellable: AnyCancellable?
    private var averageColorTask: Task<Void, Never>?
    /// Position requested by the last seek; players keep reporting the old position for a moment afterwards.
    private var pendingSeek: (target: TimeInterval, requestedAt: Date)?
    private var debounceIdleTask: Task<Void, Never>?
    private var trackCommandTask: Task<Void, Never>?
    private var playingSettleTask: Task<Void, Never>?
    private var reportedIsPlaying = false
    private var lastReportedPlayingChange: Date = .distantPast
    private var availabilityTask: Task<Void, Never>?
    private var runtimeFailureTask: Task<Void, Never>?
    private var runtimeRecoveryTask: Task<Void, Never>?
    private var runtimeRecoveryAttempts = 0
    private var noticeDismissalTask: Task<Void, Never>?
    private var isDestroyed = false
    private var lastNoticedFailure: NowPlayingFailure?

    // Helper to check if macOS can use NowPlayingController
    @Published private(set) var preferredMediaController: MediaControllerType
    @Published private(set) var nowPlayingAvailability: NowPlayingAvailability = .unchecked
    @Published private(set) var effectiveMediaController: MediaControllerType?
    /// Media sources playing at the same time (several sources on), in priority order.
    @Published private(set) var playingSourceTypes: [MediaControllerType] = []
    @Published private(set) var nowPlayingNotice: NowPlayingFallbackNotice?

    // Active controller
    private var activeController: (any MediaControllerProtocol)?
    /// Source types the active controller was built from while multiple sources are on; nil in
    /// single-source mode. Used to skip rebuilding (and respawning child controllers) on no-op edits.
    private var activeSourceTypes: [MediaControllerType]?
    private var sourceConfigurationCancellable: AnyCancellable?

    /// Whether the current source is reachable right now. Settings uses this to show
    /// live connection state for sources that depend on an external component.
    var isActiveControllerLive: Bool {
        activeController?.isActive() ?? false
    }

    /// Identifier of the browser extension driving playback, when that is the active
    /// source. Nil for every other source.
    var connectedBrowserExtensionIdentifier: String? {
        get async {
            guard let controller = activeController as? YouTubeMusicPWAController else { return nil }
            return await controller.connectedExtensionIdentifier
        }
    }

    /// Whether the app behind the current music source is open. Kept apart from
    /// `isActive()`, which source selection relies on and Now Playing always reports as true.
    var isMusicAppRunning: Bool {
        if isPlaying { return true }
        // Nil until something has played, and nil would match any process without a bundle ID.
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
        return NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleIdentifier }
    }

    // Published properties for UI
    @Published var songTitle: String = ""
    @Published var artistName: String = ""
    @Published var albumArt: NSImage = defaultImage
    @Published var isPlaying = false
    @Published var album: String = ""
    @Published var isPlayerIdle: Bool = true
    @Published var animations: BoringAnimations = .init()
    @Published var avgColor: NSColor = .white
    /// Dominant saturated colour of the artwork; nil when the art is essentially monochrome.
    @Published var vibrantColor: NSColor?
    /// A second, clearly different artwork colour (nil if the art is basically one colour).
    @Published var vibrantSecondaryColor: NSColor?
    @Published var bundleIdentifier: String?
    @Published var audioCaptureBundleIdentifiers: [String] = []
    @Published var songDuration: TimeInterval = 0
    @Published var elapsedTime: TimeInterval = 0
    @Published var timestampDate: Date = .init()
    @Published var playbackRate: Double = 1
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var volume: Double = 0.5
    @Published var usingAppIconForArtwork: Bool = false
    /// Per-channel gating advertised by the active (or, with multiple sources, the live) source.
    @Published var channelPolicy: MediaChannelPolicy = .allSupported

    // Lyrics are now managed by LyricsService
    var lyricsService: LyricsService { LyricsService.shared }
    var currentLyrics: String { lyricsService.currentLyrics }
    var isFetchingLyrics: Bool { lyricsService.isFetchingLyrics }
    var syncedLyrics: [(time: Double, text: String)] { lyricsService.syncedLyrics }
    @Published var isFavoriteTrack: Bool = false
    @Published var isExplicit: Bool = false
    /// Browser tabs currently playing audio, YouTube first
    @Published var audioSources: [AudioSource] = []
    /// Title of the tab picked with the arrows in the island
    @Published var selectedAudioSource: String? = nil
    /// Tabs that played audio, kept in the list while open although their sound indicator is gone
    @Published private var knownAudioSources: Set<String> = []
    /// Play state set from the island, trusted until the tab's sound indicator catches up
    @Published private var playbackOverrides: [String: PlaybackOverride] = [:]

    private struct PlaybackOverride {
        let playing: Bool
        let date = Date()
    }

    private var artworkData: Data?
    /// The last playback snapshot handed to `LastFMManager`; stream events that change
    /// nothing it cares about (position ticks, volume, artwork) are not forwarded.
    private var lastScrobbleSnapshot: LastFMPlaybackSnapshot?
    private var explicitContentLookupTask: Task<Void, Never>?

    // Store last values at the time artwork was changed
    private var lastArtworkTitle: String = ""
    private var lastArtworkArtist: String = ""
    private var lastArtworkAlbum: String = ""
    private var lastArtworkBundleIdentifier: String?

    @Published var isFlipping: Bool = false
    private var flipWorkItem: DispatchWorkItem?

    @Published var isTransitioning: Bool = false
    private var transitionWorkItem: DispatchWorkItem?

    private var pearPortObserver: AnyCancellable?
    private var browserBridgePortObserver: AnyCancellable?
    /// Global and local monitors for the keyboard play/previous/next keys.
    private var transportKeyMonitors: [Any] = []
    private var transportRefreshTask: Task<Void, Never>?
    /// Players need a moment to apply a transport command before a read
    /// reports the new position.
    private static let transportRefreshDelay: Duration = .milliseconds(300)

    // MARK: - Initialization
    init() {
        Self.migrateMediaControllerPreferenceIfNeeded()
        preferredMediaController = Defaults[.mediaController]
        observeLyricsSetting()

        if Defaults[.enableMultipleMediaSources] {
            activateMultipleSourcesIfNeeded()
        } else {
            activatePreferredSingleSource()
        }

        // Debounced so a burst of edits (dragging/toggling the priority list) rebuilds once.
        sourceConfigurationCancellable = Defaults.publisher(
            keys: .enableMultipleMediaSources, .mediaSourcePriority, options: []
        )
        .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applySourceConfiguration()
            }
        }

        pearPortObserver = Defaults.publisher(.pearAPIPort, options: []).sink { [weak self] change in
            Task { @MainActor [weak self] in
                guard let self, !self.isDestroyed,
                      change.newValue != change.oldValue,
                      Defaults[.pearAPIPort] == change.newValue
                else { return }
                if let sourceTypes = self.activeSourceTypes {
                    // Rebuild so the YouTube Music child reconnects on the new port.
                    if sourceTypes.contains(.youtubeMusic) {
                        self.activateMultipleSourcesIfNeeded(force: true)
                    }
                    return
                }
                guard self.effectiveMediaController == .youtubeMusic,
                      let configuration = YouTubeMusicConfiguration.default.withLoopbackPort(change.newValue)
                else { return }
                // Replacement uses the same teardown and publication boundary as a source change.
                self.activateController(YouTubeMusicController(configuration: configuration), type: .youtubeMusic)
            }
        }

        browserBridgePortObserver = Defaults.publisher(.browserBridgePort, options: []).sink { [weak self] change in
            Task { @MainActor [weak self] in
                guard let self, !self.isDestroyed,
                      self.effectiveMediaController == .youtubeMusicPWA,
                      change.newValue != change.oldValue,
                      Defaults[.browserBridgePort] == change.newValue,
                      BrowserBridgeConfiguration.validPorts.contains(change.newValue)
                else { return }
                // Rebinding the listener means a new controller; the old one closes its port.
                self.activateController(
                    YouTubeMusicPWAController(port: UInt16(change.newValue)),
                    type: .youtubeMusicPWA
                )
            }
        }
        observeTransportKeys()
    }

    /// Hands a regenerated pairing token to the running bridge, if that source is active.
    func browserBridgeTokenDidChange(_ token: String) {
        (activeController as? YouTubeMusicPWAController)?.updatePairingToken(token)
    }

    /// The keyboard previous key restarts the current track instead of going
    /// back when it is a few seconds in. Spotify and the other AppleScript
    /// players post no change notification for a restart (same track, still
    /// playing), so the progress bar kept extrapolating from the old position.
    /// Watching the keys (never consuming them) lets the manager re-read the
    /// player so the bar jumps back to 0:00.
    private func observeTransportKeys() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard TransportKey.isKeyDown(event) else { return }
            MainActor.assumeIsolated { self?.refreshAfterTransportCommand() }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined, handler: handler) {
            transportKeyMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .systemDefined, handler: { event in
            handler(event)
            return event
        }) {
            transportKeyMonitors.append(local)
        }
    }

    private func refreshAfterTransportCommand() {
        transportRefreshTask?.cancel()
        transportRefreshTask = Task { @MainActor [weak self] in
            // Read after a queued previous/next command has been sent.
            await self?.trackCommandTask?.value
            try? await Task.sleep(for: Self.transportRefreshDelay)
            guard !Task.isCancelled, let self, !self.isDestroyed else { return }
            await self.activeController?.updatePlaybackInfo()
        }
    }

    private static func migrateMediaControllerPreferenceIfNeeded() {
        guard !Defaults[.didMigrateMediaControllerChoice] else { return }

        let firstLaunch = UserDefaults.standard.object(forKey: "firstLaunch") as? Bool ?? true
        let hasStoredController = UserDefaults.standard.object(forKey: "mediaController") != nil
        Defaults[.didChooseMediaController] = Defaults[.didChooseMediaController]
            || hasStoredController
            || !firstLaunch
        Defaults[.didMigrateMediaControllerChoice] = true
    }

    deinit {
        debounceIdleTask?.cancel()
        trackCommandTask?.cancel()
        playingSettleTask?.cancel()
        availabilityTask?.cancel()
        runtimeFailureTask?.cancel()
        runtimeRecoveryTask?.cancel()
        noticeDismissalTask?.cancel()
        transportRefreshTask?.cancel()
        controllerCancellables.removeAll()
        explicitContentLookupTask?.cancel()
        explicitContentLookupTask = nil
        flipWorkItem?.cancel()
        transitionWorkItem?.cancel()
    }

    func destroy() {
        guard !isDestroyed else { return }
        isDestroyed = true
        pearPortObserver = nil
        transportKeyMonitors.forEach(NSEvent.removeMonitor)
        transportKeyMonitors.removeAll()
        transportRefreshTask?.cancel()
        transportRefreshTask = nil
        sourceConfigurationCancellable = nil
        browserBridgePortObserver = nil

        debounceIdleTask?.cancel()
        trackCommandTask?.cancel()
        trackCommandTask = nil
        playingSettleTask?.cancel()
        availabilityTask?.cancel()
        runtimeFailureTask?.cancel()
        runtimeRecoveryTask?.cancel()
        noticeDismissalTask?.cancel()
        availabilityTask = nil
        runtimeFailureTask = nil
        runtimeRecoveryTask = nil
        runtimeRecoveryAttempts = 0
        noticeDismissalTask = nil
        controllerCancellables.removeAll()
        explicitContentLookupTask?.cancel()
        explicitContentLookupTask = nil
        lyricsSettingCancellable?.cancel()
        lyricsSettingCancellable = nil
        flipWorkItem?.cancel()
        transitionWorkItem?.cancel()
        if let activeController {
            stopConnections(of: activeController)
        }

        activeController = nil
        activeSourceTypes = nil
        effectiveMediaController = nil
        isExplicit = false
        nowPlayingNotice = nil
    }

    func selectMediaController(_ type: MediaControllerType) {
        guard !isDestroyed else { return }

        Defaults[.mediaController] = type
        Defaults[.didChooseMediaController] = true
        preferredMediaController = type
        // With multiple sources on, the priority list decides what runs; the choice is kept for
        // single-source mode and for seeding the list.
        guard activeSourceTypes == nil else { return }
        cancelRuntimeRecovery()
        clearNotice()

        if type == .nowPlaying {
            if nowPlayingAvailability == .available {
                activateControllerIfNeeded(.nowPlaying)
            } else {
                activateFallback()
                refreshNowPlayingAvailability()
            }
        } else {
            activateControllerIfNeeded(type)
        }
    }

    // MARK: - Source configuration

    private func activatePreferredSingleSource() {
        if preferredMediaController == .nowPlaying {
            if nowPlayingAvailability == .available {
                activateControllerIfNeeded(.nowPlaying)
            } else {
                activateFallback()
                ensureNowPlayingAvailabilityChecked()
            }
        } else {
            activateControllerIfNeeded(preferredMediaController)
        }
    }

    private func applySourceConfiguration() {
        guard !isDestroyed else { return }

        if Defaults[.enableMultipleMediaSources] {
            if activeSourceTypes == nil {
                // Entering multi-source mode: the single-source fallback notice no longer applies.
                clearNotice()
            }
            activateMultipleSourcesIfNeeded()
        } else if activeSourceTypes != nil {
            // Leaving multi-source mode: go back to the single preferred source.
            activeSourceTypes = nil
            cancelRuntimeRecovery()
            clearNotice()
            effectiveMediaController = nil
            activatePreferredSingleSource()
        }
    }

    /// Whether Now Playing is part of the current configuration (single choice or enabled list entry).
    private var wantsNowPlaying: Bool {
        if Defaults[.enableMultipleMediaSources] {
            return Defaults[.mediaSourcePriority].enabledTypesInPriority.contains(.nowPlaying)
        }
        return preferredMediaController == .nowPlaying
    }

    /// Enabled source types in priority order that can run right now. Now Playing is included only
    /// once its availability probe succeeded. Never empty, so the player is never dead.
    private func runnableMultipleSourceTypes() -> [MediaControllerType] {
        var types = Defaults[.mediaSourcePriority].enabledTypesInPriority
        if types.contains(.nowPlaying), nowPlayingAvailability != .available {
            types.removeAll { $0 == .nowPlaying }
        }
        if types.isEmpty {
            types = [preferredMediaController == .nowPlaying ? resolvedNowPlayingFallback() : preferredMediaController]
        }
        return types
    }

    private func activateMultipleSourcesIfNeeded(force: Bool = false) {
        guard !isDestroyed else { return }

        if !Defaults[.didSeedMediaSourcePriority] {
            Defaults[.mediaSourcePriority] = MediaSourceEntry.seededList(preferred: preferredMediaController)
            Defaults[.didSeedMediaSourcePriority] = true
        }
        if wantsNowPlaying {
            ensureNowPlayingAvailabilityChecked()
        }

        let types = runnableMultipleSourceTypes()
        guard force || activeController == nil || types != activeSourceTypes else { return }

        var sources: [PriorityMediaController.Source] = []
        for type in types {
            do {
                sources.append(.init(type: type, controller: try makeController(for: type)))
            } catch {
                if type == .nowPlaying {
                    nowPlayingAvailability = .unavailable(.setup)
                }
            }
        }
        if sources.isEmpty {
            sources = [.init(type: .appleMusic, controller: AppleMusicController())]
        }

        if sources.count == 1, let source = sources.first {
            activateController(source.controller, type: source.type)
        } else {
            let composite = PriorityMediaController(sources: sources)
            activateController(composite, type: composite.liveType ?? sources[0].type)
            composite.$liveType
                .compactMap { $0 }
                .removeDuplicates()
                .sink { [weak self, weak composite] type in
                    guard let self, let composite, self.activeController === composite else { return }
                    self.effectiveMediaController = type
                }
                .store(in: &controllerCancellables)
            composite.$playingTypes
                .removeDuplicates()
                .sink { [weak self, weak composite] types in
                    guard let self, let composite, self.activeController === composite else { return }
                    self.playingSourceTypes = types
                }
                .store(in: &controllerCancellables)
        }
        activeSourceTypes = types
    }

    /// The concrete controllers behind `controller` (the children of a composite, else itself).
    private func leafControllers(of controller: any MediaControllerProtocol) -> [any MediaControllerProtocol] {
        if let composite = controller as? PriorityMediaController {
            return composite.sources.map(\.controller)
        }
        return [controller]
    }

    private func stopConnections(of controller: any MediaControllerProtocol) {
        for leaf in leafControllers(of: controller) {
            (leaf as? any NowPlayingRuntimeControlling)?.stopRuntimeStream()
            (leaf as? YouTubeMusicController)?.stopConnection()
            (leaf as? YouTubeMusicPWAController)?.stopBridge()
        }
    }

    private func resolvedNowPlayingFallback() -> MediaControllerType {
        guard let bundleIdentifier = Defaults[.lastSupportedNowPlayingBundleIdentifier],
              let controller = MediaControllerType(nowPlayingBundleIdentifier: bundleIdentifier)
        else {
            return .appleMusic
        }

        return controller
    }

    func ensureNowPlayingAvailabilityChecked() {
        guard nowPlayingAvailability == .unchecked else { return }
        startAvailabilityCheck()
    }

    func refreshNowPlayingAvailability() {
        cancelRuntimeRecovery()
        startAvailabilityCheck()
    }

    private func startAvailabilityCheck() {
        guard !isDestroyed, availabilityTask == nil else { return }

        nowPlayingAvailability = .checking
        availabilityTask = Task { @MainActor [weak self] in
            let availability: NowPlayingAvailability
            do {
                availability = try await MediaChecker().checkAvailability(maxAttempts: 3)
            } catch is CancellationError {
                return
            } catch {
                availability = .unavailable(.probe)
            }

            guard let self, !self.isDestroyed else { return }
            self.availabilityTask = nil
            self.nowPlayingAvailability = availability

            if availability.needsAnotherRecovery(afterAttempts: self.runtimeRecoveryAttempts), self.wantsNowPlaying {
                self.scheduleRuntimeRecovery()
            }

            if self.activeSourceTypes != nil {
                // Multiple sources: Now Playing joins or leaves the composite; other sources keep running.
                if availability == .available {
                    self.clearNotice()
                }
                self.activateMultipleSourcesIfNeeded()
            } else if availability == .available {
                self.clearNotice()
                if self.preferredMediaController == .nowPlaying {
                    self.activateControllerIfNeeded(.nowPlaying)
                }
            } else if self.preferredMediaController == .nowPlaying,
                      let failure = availability.failure {
                let noticeFailure = Defaults[.didChooseMediaController] ? failure : nil
                self.activateFallback(noticeFailure: noticeFailure)
            }
        }
    }

    private func activateFallback(noticeFailure: NowPlayingFailure? = nil) {
        let fallbackController = resolvedNowPlayingFallback()

        if let noticeFailure {
            requestNotice(fallbackController: fallbackController, failure: noticeFailure)
        }

        activateControllerIfNeeded(fallbackController)
    }

    private func requestNotice(
        fallbackController: MediaControllerType,
        failure: NowPlayingFailure
    ) {
        guard lastNoticedFailure != failure else { return }
        lastNoticedFailure = failure

        noticeDismissalTask?.cancel()
        noticeDismissalTask = nil
        nowPlayingNotice = NowPlayingFallbackNotice(
            fallbackSource: fallbackController,
            failure: failure
        )
    }

    @discardableResult
    func markNowPlayingNoticePresented(_ noticeID: UUID) -> Bool {
        guard nowPlayingNotice?.id == noticeID,
              noticeDismissalTask == nil
        else {
            return false
        }

        noticeDismissalTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: Self.noticeDuration)
            } catch {
                return
            }
            guard self.nowPlayingNotice?.id == noticeID else { return }
            self.nowPlayingNotice = nil
            self.noticeDismissalTask = nil
        }
        return true
    }

    private func clearNotice() {
        noticeDismissalTask?.cancel()
        noticeDismissalTask = nil
        nowPlayingNotice = nil
        lastNoticedFailure = nil
    }

    private func activateControllerIfNeeded(_ type: MediaControllerType) {
        guard !isDestroyed,
              activeController == nil || effectiveMediaController != type || activeSourceTypes != nil
        else {
            return
        }

        do {
            let controller = try makeController(for: type)
            activateController(controller, type: type)
        } catch {
            if type == .nowPlaying {
                let failure = NowPlayingFailure.setup
                nowPlayingAvailability = .unavailable(failure)
                let noticeFailure = Defaults[.didChooseMediaController] ? failure : nil
                activateFallback(noticeFailure: noticeFailure)
                return
            }

            guard type != .appleMusic else { return }
            activateController(AppleMusicController(), type: .appleMusic)
        }
    }

    private func makeController(
        for type: MediaControllerType
    ) throws -> any MediaControllerProtocol {
        switch type {
        case .nowPlaying:
            try NowPlayingController()
        case .appleMusic:
            AppleMusicController()
        case .spotify:
            SpotifyController()
        case .youtubeMusic:
            YouTubeMusicController(
                configuration: YouTubeMusicConfiguration.default.withLoopbackPort(Defaults[.pearAPIPort]) ?? .default
            )
        case .kaset:
            KasetController()
        case .youtubeMusicPWA:
            YouTubeMusicPWAController(port: BrowserBridgeConfiguration.validPort(Defaults[.browserBridgePort]))
        }
    }

    private func activateController(
        _ controller: any MediaControllerProtocol,
        type: MediaControllerType
    ) {
        let isReplacingController = activeController != nil

        runtimeFailureTask?.cancel()
        runtimeFailureTask = nil
        if let activeController {
            stopConnections(of: activeController)
        }
        controllerCancellables.removeAll()
        activeSourceTypes = nil
        playingSourceTypes = []

        flipWorkItem?.cancel()
        trackCommandTask?.cancel()
        trackCommandTask = nil
        if isReplacingController {
            resetPublishedPlaybackState()
        }
        activeController = controller
        effectiveMediaController = type
        channelPolicy = controller.channelPolicy
        let runtimeControllers = leafControllers(of: controller).compactMap { $0 as? any NowPlayingRuntimeControlling }

        controller.playbackStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self, controller] state in
                guard let self,
                      self.activeController === controller,
                      state.lastUpdated != .distantPast
                else {
                    return
                }
                if !runtimeControllers.isEmpty {
                    // A real playback update means the stream is alive, so recovery starts fresh next time.
                    self.runtimeRecoveryAttempts = 0
                }
                self.updateFromPlaybackState(state)
            }
            .store(in: &controllerCancellables)

        if let runtimeController = runtimeControllers.first {
            runtimeFailureTask = Task { @MainActor [weak self, runtimeController] in
                for await _ in runtimeController.runtimeFailures {
                    guard let self else { return }
                    self.handleRuntimeFailure(from: runtimeController)
                }
            }
        }

        forceUpdate()
        runtimeControllers.forEach { $0.startRuntimeStream() }
    }

    private func resetPublishedPlaybackState() {
        debounceIdleTask?.cancel()
        debounceIdleTask = nil
        playingSettleTask?.cancel()
        playingSettleTask = nil
        reportedIsPlaying = false
        lastReportedPlayingChange = .distantPast

        songTitle = ""
        artistName = ""
        album = ""
        albumArt = defaultImage
        isPlaying = false
        isPlayerIdle = true
        avgColor = .white
        vibrantColor = nil
        vibrantSecondaryColor = nil
        bundleIdentifier = nil
        audioCaptureBundleIdentifiers = []
        songDuration = 0
        elapsedTime = 0
        timestampDate = Date()
        playbackRate = 1
        isShuffled = false
        repeatMode = .off
        volume = 0.5
        usingAppIconForArtwork = false
        isFavoriteTrack = false

        artworkData = nil
        lastArtworkTitle = ""
        lastArtworkArtist = ""
        lastArtworkAlbum = ""
        lastArtworkBundleIdentifier = nil
        lyricsService.clearLyrics()
    }

    private func handleRuntimeFailure(from controller: any NowPlayingRuntimeControlling) {
        if activeSourceTypes != nil {
            guard let activeController,
                  leafControllers(of: activeController).contains(where: { $0 === controller })
            else {
                return
            }
            NSLog("Now Playing runtime stream failed; continuing with the other media sources")
            nowPlayingAvailability = .unavailable(.runtime)
            activateMultipleSourcesIfNeeded()
            scheduleRuntimeRecovery()
            return
        }

        guard activeController === controller,
              effectiveMediaController == .nowPlaying,
              preferredMediaController == .nowPlaying
        else {
            return
        }

        NSLog("Now Playing runtime stream failed; switching to fallback")
        let failure = NowPlayingFailure.runtime
        nowPlayingAvailability = .unavailable(failure)
        let noticeFailure = Defaults[.didChooseMediaController] ? failure : nil
        activateFallback(noticeFailure: noticeFailure)
        scheduleRuntimeRecovery()
    }

    private func scheduleRuntimeRecovery() {
        runtimeRecoveryTask?.cancel()

        // Back off 1s, 2s, 4s… capped at 60s so a stream that dies immediately cannot respawn processes every second.
        let delay = min(
            Self.runtimeRecoveryDelay * (1 << min(runtimeRecoveryAttempts, 6)),
            Self.maxRuntimeRecoveryDelay
        )
        runtimeRecoveryAttempts += 1
        NSLog("Scheduling Now Playing runtime recovery in \(delay) (attempt \(runtimeRecoveryAttempts))")

        runtimeRecoveryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }

            guard let self,
                  !self.isDestroyed,
                  self.wantsNowPlaying
            else {
                return
            }

            self.runtimeRecoveryTask = nil
            self.startAvailabilityCheck()
        }
    }

    private func cancelRuntimeRecovery() {
        runtimeRecoveryTask?.cancel()
        runtimeRecoveryTask = nil
        runtimeRecoveryAttempts = 0
    }

    // MARK: - Update Methods
    /// Some players toggle between playing and paused dozens of times while a track buffers.
    /// A change after a quiet period is shown immediately; rapid ones wait until they settle.
    private func handleReportedPlaying(_ state: PlaybackState) {
        guard state.isPlaying != reportedIsPlaying else { return }

        let now = Date()
        let wasSettled = now.timeIntervalSince(lastReportedPlayingChange) >= Self.playingSettleInterval
        reportedIsPlaying = state.isPlaying
        lastReportedPlayingChange = now
        playingSettleTask?.cancel()

        if wasSettled {
            applyPlaying(state)
        } else {
            playingSettleTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.playingSettleInterval))
                guard !Task.isCancelled else { return }
                self?.applyPlaying(state)
            }
        }
    }

    private func applyPlaying(_ state: PlaybackState) {
        guard state.isPlaying != self.isPlaying else { return }

        NSLog("Playback state changed: \(state.isPlaying ? "Playing" : "Paused")")
        withAnimation(.smooth) {
            self.isPlaying = state.isPlaying
            self.updateIdleState(state: state.isPlaying)
        }

        if state.isPlaying && !state.title.isEmpty && !state.artist.isEmpty {
            self.updateSneakPeek()
        }
    }

    private func updateFromPlaybackState(_ state: PlaybackState) {
        guard state.lastUpdated != .distantPast else { return }

        if effectiveMediaController == .nowPlaying,
           MediaControllerType(nowPlayingBundleIdentifier: state.bundleIdentifier) != nil,
           Defaults[.lastSupportedNowPlayingBundleIdentifier] != state.bundleIdentifier {
            Defaults[.lastSupportedNowPlayingBundleIdentifier] = state.bundleIdentifier
        }

        // Check for playback state changes (playing/paused)
        handleReportedPlaying(state)

        // Check for changes in track metadata using last artwork change values
        let titleChanged = state.title != self.lastArtworkTitle
        let artistChanged = state.artist != self.lastArtworkArtist
        let albumChanged = state.album != self.lastArtworkAlbum
        let bundleChanged = state.bundleIdentifier != self.lastArtworkBundleIdentifier
        let durationBecameAvailable = self.songDuration <= 0 && state.duration > 0

        // Check for artwork changes
        let artworkChanged = state.artwork != nil && state.artwork != self.artworkData
        let hasContentChange = titleChanged || artistChanged || albumChanged || artworkChanged || bundleChanged

        // Handle artwork and visual transitions for changed content
        if hasContentChange {
            self.triggerFlipAnimation()

            if artworkChanged, let artwork = state.artwork {
                self.updateArtwork(artwork)
            } else if state.artwork == nil {
                // Try to use app icon if no artwork but track changed
                if let appIconImage = appIconAsNSImage(for: state.bundleIdentifier) {
                    self.usingAppIconForArtwork = true
                    self.updateAlbumArt(newAlbumArt: appIconImage)
                } else {
                    self.usingAppIconForArtwork = false
                    self.updateAlbumArt(newAlbumArt: defaultImage)
                }
            }
            self.artworkData = state.artwork

            // Metadata can change while the artwork remains identical.
            self.lastArtworkTitle = state.title
            self.lastArtworkArtist = state.artist
            self.lastArtworkAlbum = state.album
            self.lastArtworkBundleIdentifier = state.bundleIdentifier

            // Only update sneak peek if there's actual content and something changed
            if !state.title.isEmpty && !state.artist.isEmpty && state.isPlaying {
                self.updateSneakPeek()
            }

            // Fetch lyrics on content change
            self.fetchLyricsIfAvailable(
                bundleIdentifier: state.bundleIdentifier,
                title: state.title,
                artist: state.artist,
                album: state.album,
                duration: state.duration
            )

            // Resolve explicit tag for Apple Music via iTunes Search
            self.fetchExplicitnessIfAvailable(
                bundleIdentifier: state.bundleIdentifier,
                title: state.title,
                artist: state.artist,
                album: state.album,
                duration: state.duration
            )
        } else if durationBecameAvailable,
                  currentLyrics.isEmpty,
                  syncedLyrics.isEmpty,
                  !state.title.isEmpty {
            // Some media providers publish duration after the other metadata.
            // Retry with this stronger matching evidence when the first lookup found nothing.
            self.fetchLyricsIfAvailable(
                bundleIdentifier: state.bundleIdentifier,
                title: state.title,
                artist: state.artist,
                album: state.album,
                duration: state.duration
            )
        }

        if let seek = pendingSeek {
            let age = Date().timeIntervalSince(seek.requestedAt)
            let expected = seek.target + (state.isPlaying ? age * state.playbackRate : 0)
            if abs(state.currentTime - expected) < 1.5 { pendingSeek = nil }
        }

        // Capabilities can follow the playing app (Now Playing) or the live source (multiple sources).
        let policy = activeController?.channelPolicy ?? .allSupported
        if policy != channelPolicy {
            channelPolicy = policy
        }
        let timeChanged = state.currentTime != self.elapsedTime
        let durationChanged = state.duration != self.songDuration
        let playbackRateChanged = state.playbackRate != self.playbackRate
        let shuffleChanged = state.isShuffled != self.isShuffled
        let repeatModeChanged = state.repeatMode != self.repeatMode
        let volumeChanged = state.volume != self.volume

        if state.title != self.songTitle {
            self.songTitle = state.title
        }

        if state.artist != self.artistName {
            self.artistName = state.artist
        }

        if state.album != self.album {
            self.album = state.album
        }

        if timeChanged {
            self.elapsedTime = state.currentTime
        }

        if durationChanged {
            self.songDuration = state.duration
            // Duration often arrives after title/artist; re-resolve so we can
            // discriminate explicit vs cleaned catalog versions.
            if !state.title.isEmpty {
                self.fetchExplicitnessIfAvailable(
                    bundleIdentifier: state.bundleIdentifier,
                    title: state.title,
                    artist: state.artist,
                    album: state.album,
                    duration: state.duration
                )
            }
        }

        if playbackRateChanged {
            self.playbackRate = state.playbackRate
        }

        if shuffleChanged {
            self.isShuffled = state.isShuffled
        }

        if state.bundleIdentifier != self.bundleIdentifier {
            self.bundleIdentifier = state.bundleIdentifier
        }

        let captureBundleIDs = state.effectiveAudioCaptureBundleIdentifiers
        if captureBundleIDs != self.audioCaptureBundleIdentifiers {
            self.audioCaptureBundleIdentifiers = captureBundleIDs
        }

        if repeatModeChanged {
            self.repeatMode = state.repeatMode
        }
        if state.isFavorite != self.isFavoriteTrack {
            self.isFavoriteTrack = state.isFavorite
        }

        if volumeChanged {
            self.volume = state.volume
        }

        // The slider extrapolates from (elapsedTime, timestampDate); only
        // republish when an extrapolation input actually changed — otherwise
        // every no-op stream event invalidates the whole view tree. The date
        // can change on its own, e.g. when a track restarts from the same
        // elapsed time or resumes from a pause.
        if state.lastUpdated != self.timestampDate {
            self.timestampDate = state.lastUpdated
        }

        handleLastFMScrobbling(state: state)
    }

    private func handleLastFMScrobbling(state: PlaybackState) {
        guard Defaults[.lastFmEnabled] else {
            lastScrobbleSnapshot = nil
            return
        }

        let snapshot = LastFMPlaybackSnapshot(
            title: state.title,
            artist: state.artist,
            album: state.album,
            duration: state.duration,
            isPlaying: state.isPlaying
        )
        guard snapshot != lastScrobbleSnapshot else { return }
        lastScrobbleSnapshot = snapshot
        LastFMManager.shared.handlePlaybackUpdate(snapshot)
    }

    func toggleFavoriteTrack() {
        guard channelPolicy.favorite == .supported else { return }
        // Toggle based on current state
        setFavorite(!isFavoriteTrack)
    }

    func setFavorite(_ favorite: Bool) {
        guard channelPolicy.favorite == .supported else { return }
        guard let controller = activeController else { return }

        // Controllers show the new state at once and reconcile with the player themselves.
        Task { @MainActor in
            await controller.setFavorite(favorite)
        }
    }

    /// Placeholder dislike function
    func dislikeCurrentTrack() {
        setFavorite(false)
    }

    // MARK: - Explicit content
    private func fetchExplicitnessIfAvailable(
        bundleIdentifier: String?,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval
    ) {
        explicitContentLookupTask?.cancel()

        guard let bundleIdentifier,
              bundleIdentifier == MediaAppBundleID.appleMusic
                || bundleIdentifier.contains(MediaAppBundleID.appleMusic),
              !title.isEmpty
        else {
            isExplicit = false
            return
        }

        // Clear immediately so the previous track's badge doesn't linger.
        isExplicit = false

        explicitContentLookupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let value = await ExplicitContentService.shared.resolve(
                bundleIdentifier: bundleIdentifier,
                title: title,
                artist: artist,
                album: album,
                duration: duration
            )
            guard !Task.isCancelled else { return }
            self.isExplicit = value
        }
    }

    // MARK: - Lyrics
    /// Lyrics are otherwise fetched only on track change, so a setting turned
    /// on mid-song would show nothing until the next track.
    private func observeLyricsSetting() {
        lyricsSettingCancellable = Defaults.publisher(keys: .enableLyrics, .showLiveLyrics, options: [])
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.isDestroyed else { return }
                    self.fetchLyricsIfAvailable(
                        bundleIdentifier: self.bundleIdentifier,
                        title: self.songTitle,
                        artist: self.artistName,
                        album: self.album,
                        duration: self.songDuration
                    )
                }
            }
    }

    private func fetchLyricsIfAvailable(
        bundleIdentifier: String?,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval
    ) {
        guard Defaults[.enableLyrics] || Defaults[.showClosedNotchLyrics] || Defaults[.showLiveLyrics],
              !title.isEmpty else {
            Task { @MainActor in
                lyricsService.clearLyrics()
            }
            return
        }

        Task { @MainActor in
            await lyricsService.fetchLyrics(
                bundleIdentifier: bundleIdentifier,
                title: title,
                artist: artist,
                album: album,
                duration: duration
            )
        }
    }

    private func triggerFlipAnimation() {
        // Cancel any existing animation
        flipWorkItem?.cancel()

        // Create a new animation
        let workItem = DispatchWorkItem { [weak self] in
            self?.isFlipping = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                self?.isFlipping = false
            }
        }

        flipWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    /// Largest artwork side kept in memory: the 120 pt album art on a 2x display, plus headroom for
    /// the scaled lighting-effect background.
    nonisolated private static let artworkMaxPixelSize = 600

    private func updateArtwork(_ artworkData: Data) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            if let artworkImage = NSImage.downsampled(from: artworkData, maxPixelSize: Self.artworkMaxPixelSize) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.artworkData == artworkData else { return }
                    self.usingAppIconForArtwork = false
                    self.updateAlbumArt(newAlbumArt: artworkImage)
                }
            }
        }
    }

    private func updateIdleState(state: Bool) {
        if state {
            isPlayerIdle = false
            debounceIdleTask?.cancel()
        } else {
            debounceIdleTask?.cancel()
            debounceIdleTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(Defaults[.waitInterval]))
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, !self.isPlaying else { return }
                withAnimation {
                    self.isPlayerIdle = true
                }
            }
        }
    }

    private var workItem: DispatchWorkItem?

    func updateAlbumArt(newAlbumArt: NSImage) {
        workItem?.cancel()
        averageColorTask?.cancel()
        withAnimation(.smooth) {
            self.albumArt = newAlbumArt
            if Defaults[.coloredSpectrogram] {
                self.calculateAverageColor()
            }
        }
    }

    // MARK: - Playback Position Estimation
    func estimatedPlaybackPosition(at date: Date = Date()) -> TimeInterval {
        // Right after a seek, stick to the requested position until the player reports it
        if let seek = pendingSeek {
            let age = date.timeIntervalSince(seek.requestedAt)
            if age < 2.0 {
                let expected = seek.target + (isPlaying ? age * playbackRate : 0)
                return min(max(0, expected), songDuration)
            }
            pendingSeek = nil
        }

        guard isPlaying else { return min(elapsedTime, songDuration) }

        let timeDifference = date.timeIntervalSince(timestampDate)
        let estimated = elapsedTime + (timeDifference * playbackRate)
        return min(max(0, estimated), songDuration)
    }

    func calculateAverageColor() {
        let artwork = albumArt
        averageColorTask = Task { [weak self, artwork] in
            let color = await artwork.averageColor()
            let vibrant = await artwork.vibrantColors()
            guard !Task.isCancelled,
                  let self,
                  self.albumArt === artwork else {
                return
            }

            withAnimation(.smooth) {
                self.avgColor = color ?? .white
                self.vibrantColor = vibrant?.primary
                self.vibrantSecondaryColor = vibrant?.secondary
            }
        }
    }

    private func updateSneakPeek() {
        guard isPlaying && Defaults[.enableSneakPeek] else { return }
        let styles = connectedSneakPeekStyles()
        if styles.contains(.standard) {
            NotchUIEventBus.events.send(.sneakPeek(type: .music, value: 0, duration: Defaults[.sneakPeekDuration]))
        }
        if styles.contains(.inline) {
            NotchUIEventBus.events.send(.expandingView(type: .music))
        }
    }

    /// Follows the next of the media sources that play at the same time.
    func followNextPlayingSource() {
        guard let composite = activeController as? PriorityMediaController,
              let next = Self.nextPlayingSource(after: effectiveMediaController, in: playingSourceTypes)
        else { return }
        composite.followedType = next
    }

    // MARK: - Public Methods for controlling playback
    func playPause() {
        Task {
            await activeController?.togglePlay()
        }
    }

    func play() {
        Task {
            await playAsync()
        }
    }

    func pause() {
        Task {
            await pauseAsync()
        }
    }

    @MainActor
    func playAsync() async {
        await activeController?.play()
    }

    @MainActor
    func pauseAsync() async {
        await activeController?.pause()
    }

    func toggleShuffle() {
        Task {
            await activeController?.toggleShuffle()
        }
    }

    func toggleRepeat() {
        Task {
            await activeController?.toggleRepeat()
        }
    }

    func togglePlay() {
        if isShowingOtherSource, let source = currentAudioSource, let bundleID = bundleIdentifier {
            toggleShownSourcePlayback(source, bundleID: bundleID)
            return
        }
        if let source = currentAudioSource {
            playbackOverrides[source.title] = PlaybackOverride(playing: !isPlaying)
        }
        Task {
            await activeController?.togglePlay()
        }
    }

    func nextTrack() {
        enqueueTrackCommand { controller in
            await controller.nextTrack()
        }
        refreshAfterTransportCommand()
    }

    func previousTrack() {
        enqueueTrackCommand { controller in
            await controller.previousTrack()
        }
        refreshAfterTransportCommand()
    }

    private func enqueueTrackCommand(_ operation: @escaping (any MediaControllerProtocol) async -> Void) {
        guard let controller = activeController else { return }
        let previousTask = trackCommandTask
        trackCommandTask = Task {
            await previousTask?.value
            await operation(controller)
        }
    }

    func seek(to position: TimeInterval) {
        guard channelPolicy.seek == .supported else { return }
        pendingSeek = (position, Date())
        Task {
            await activeController?.seek(to: position)
        }
    }
    func skip(seconds: TimeInterval) {
        let currentPos = estimatedPlaybackPosition()
        let target = max(0, currentPos + seconds)
        let newPos = songDuration > 0 ? min(target, songDuration) : target
        seek(to: newPos)
    }

    func setVolume(to level: Double) {
        guard channelPolicy.volume == .supported else { return }
        if let controller = activeController {
            Task {
                await controller.setVolume(level)
            }
        }
    }
    func openMusicApp() {
        guard let bundleID = bundleIdentifier else {
            Log.music.error("Error: appBundleIdentifier is nil")
            return
        }

        guard Defaults[.browserTabSwitching] else {
            launchApp(bundleID: bundleID)
            return
        }
        let title = currentAudioSource?.title ?? songTitle
        Task {
            // Browsers play media in tabs: select the tab with this title first, then bring the app forward
            if await XPCHelperClient.shared.isAccessibilityAuthorized() {
                _ = await XPCHelperClient.shared.activateBrowserTab(bundleIdentifier: bundleID, title: title)
            }
            self.launchApp(bundleID: bundleID)
        }
    }

    private func launchApp(bundleID: String) {
        // Since macOS 14 an app can only bring another app forward if it is active itself,
        // and the notch never activates. On this user click, activate briefly and hand
        // activation over to the music app, otherwise the request is silently ignored.
        NSApp.activate()
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: bundleID)

        let workspace = NSWorkspace.shared
        if let appURL = workspace.urlForApplication(withBundleIdentifier: bundleID) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            workspace.openApplication(at: appURL, configuration: configuration) { (_, error) in
                if let error = error {
                    Log.music.error("Failed to launch app with bundle ID: \(bundleID), error: \(error)")
                } else {
                    Log.music.debug("Launched app with bundle ID: \(bundleID)")
                }
            }
        } else {
            Log.music.error("Failed to find app with bundle ID: \(bundleID)")
        }
    }

    func forceUpdate() {
        // Request immediate update from the active controller
        Task { [weak self] in
            if self?.activeController?.isActive() == true {
                await self?.activeController?.forceRefresh()
            }
        }
    }

    func syncVolumeFromActiveApp() async {
        // Check if bundle identifier is valid and if the app is actually running
        guard let bundleID = bundleIdentifier, !bundleID.isEmpty,
              NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == bundleID }) else { return }

        var script: String?
        if bundleID == MediaAppBundleID.appleMusic {
            script = """
            tell application "Music"
                if it is running then
                    get sound volume
                else
                    return 50
                end if
            end tell
            """
        } else if bundleID == MediaAppBundleID.spotify {
            script = """
            tell application "Spotify"
                if it is running then
                    get sound volume
                else
                    return 50
                end if
            end tell
            """
        } else {
            // For unsupported apps, don't sync volume
            return
        }

        if let volumeScript = script,
           let result = try? await AppleScriptHelper.execute(volumeScript) {
            let volumeValue = result.int32Value
            let currentVolume = Double(volumeValue) / 100.0

            await MainActor.run {
                if abs(currentVolume - self.volume) > 0.01 {
                    self.volume = currentVolume
                }
            }
        }
    }
}

extension MusicManager {
    // MARK: - Browser audio sources

    /// The tab the island follows: the one picked with the arrows or a swipe, otherwise YouTube when several
    /// tabs play, otherwise the one the browser reports as Now Playing
    var currentAudioSource: AudioSource? {
        if let selected = selectedAudioSource, let source = audioSources.first(where: { $0.title == selected }) {
            return source
        }
        let playing = audioSources.filter(sourceIsPlaying)
        if playing.count > 1 {
            return playing.first
        }
        return audioSources.first { matchesNowPlaying($0) } ?? playing.first
    }

    /// True when the island shows a tab other than the one the browser reports as Now Playing
    var isShowingOtherSource: Bool {
        currentAudioSource.map { !matchesNowPlaying($0) } ?? false
    }

    var displayIsPlaying: Bool {
        guard isShowingOtherSource, let source = currentAudioSource else { return isPlaying }
        return sourceIsPlaying(source)
    }

    var audioSourceIndex: Int? {
        currentAudioSource.flatMap { current in audioSources.firstIndex { $0.title == current.title } }
    }

    private func sourceIsPlaying(_ source: AudioSource) -> Bool {
        if let override = playbackOverrides[source.title], Date().timeIntervalSince(override.date) < 5 {
            return override.playing
        }
        return source.isPlaying
    }

    private func matchesNowPlaying(_ source: AudioSource) -> Bool {
        !songTitle.isEmpty && source.title.localizedCaseInsensitiveContains(songTitle)
    }

    /// Reads the media app's tabs through the helper when it is a browser and the setting is on;
    /// otherwise forgets any tabs listed before.
    func refreshAudioSources() {
        guard Defaults[.browserTabSwitching], let bundleID = bundleIdentifier else {
            clearAudioSources()
            return
        }
        Task {
            guard await XPCHelperClient.shared.isAccessibilityAuthorized() else {
                clearAudioSources()
                return
            }
            let json = await XPCHelperClient.shared.listAudioTabs(bundleIdentifier: bundleID)
            let object = (try? JSONSerialization.jsonObject(with: json) as? [String: Any]) ?? [:]
            // No tab list: not a browser, or its tabs can't be read
            guard Defaults[.browserTabSwitching], bundleIdentifier == bundleID,
                  let openTabs = (object["openTabs"] as? [String]).map(Set.init) else {
                clearAudioSources()
                return
            }
            let items = object["sources"] as? [[String: String]] ?? []
            var sources = items.map { AudioSource(title: $0["title"] ?? "", isPlaying: $0["playing"] == "1") }
            knownAudioSources.formUnion(sources.filter(\.isPlaying).map(\.title))
            // A closed tab, or one showing another page, has no tab with that title any more
            knownAudioSources.formIntersection(openTabs)
            let listed = Set(sources.map(\.title))
            sources += audioSources
                .filter { knownAudioSources.contains($0.title) && !listed.contains($0.title) }
                .map { AudioSource(title: $0.title, isPlaying: false) }
            playbackOverrides = playbackOverrides.filter { Date().timeIntervalSince($0.value.date) < 5 }

            let isYouTube: (AudioSource) -> Bool = { $0.title.localizedCaseInsensitiveContains("youtube") }
            sources = sources.filter(isYouTube) + sources.filter { !isYouTube($0) }
            if audioSources != sources {
                audioSources = sources
            }
            if let selected = selectedAudioSource, !sources.contains(where: { $0.title == selected }) {
                selectedAudioSource = nil
            }
        }
    }

    private func clearAudioSources() {
        if !audioSources.isEmpty { audioSources = [] }
        if selectedAudioSource != nil { selectedAudioSource = nil }
        if !knownAudioSources.isEmpty { knownAudioSources = [] }
        if !playbackOverrides.isEmpty { playbackOverrides = [:] }
    }

    func switchAudioSource(by offset: Int) {
        guard !audioSources.isEmpty else { return }
        let count = audioSources.count
        let current = audioSourceIndex ?? (offset > 0 ? -1 : 0)
        selectedAudioSource = audioSources[((current + offset) % count + count) % count].title
    }

    /// Pauses or resumes the tab shown in the island through its page player; without a usable player
    /// button the tab is opened instead, to press play there
    private func toggleShownSourcePlayback(_ source: AudioSource, bundleID: String) {
        Task {
            let result = await XPCHelperClient.shared.toggleBrowserTabPlayback(bundleIdentifier: bundleID, title: source.title)
            if result == -1 {
                _ = await XPCHelperClient.shared.activateBrowserTab(bundleIdentifier: bundleID, title: source.title)
                launchApp(bundleID: bundleID)
            } else {
                playbackOverrides[source.title] = PlaybackOverride(playing: result == 0)
            }
        }
    }
}

/// A browser tab that plays, or played, audio
struct AudioSource: Equatable {
    let title: String
    /// The tab shows a sound indicator
    let isPlaying: Bool

    /// Tab title without notification counters and the site name ("(3) Video - YouTube" → "Video")
    var displayTitle: String {
        titleParts.page
    }

    /// The site name a tab title ends with ("Video - YouTube" → "YouTube"), or empty
    var siteName: String {
        titleParts.site ?? ""
    }

    private var titleParts: (page: String, site: String?) {
        let text = title.replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
        let separators = [" - ", " — ", " | "]
        // A short last part is the site name; a long one is a description, so keep what comes before it
        if let last = separators.compactMap({ text.range(of: $0, options: .backwards) }).max(by: { $0.lowerBound < $1.lowerBound }),
           text.distance(from: last.upperBound, to: text.endIndex) <= 25 {
            return (String(text[..<last.lowerBound]), String(text[last.upperBound...]))
        }
        if let first = separators.compactMap({ text.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
            return (String(text[..<first.lowerBound]), nil)
        }
        return (text, nil)
    }
}

/// Hardware play/next/previous keys, as delivered in `.systemDefined` events.
enum TransportKey {
    /// NX_KEYTYPE_PLAY, _NEXT, _PREVIOUS, _FAST and _REWIND.
    private static let keyCodes: ClosedRange<Int> = 16...20

    static func isKeyDown(_ event: NSEvent) -> Bool {
        event.type == .systemDefined && isKeyDown(subtype: Int(event.subtype.rawValue), data1: event.data1)
    }

    /// Subtype 8 carries the key code in the high half of `data1` and the
    /// key state in bits 8-15 (0xA down, 0xB up).
    static func isKeyDown(subtype: Int, data1: Int) -> Bool {
        guard subtype == 8 else { return false }
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        let state = (data1 & 0xFF00) >> 8
        return state == 0xA && keyCodes.contains(keyCode)
    }
}
