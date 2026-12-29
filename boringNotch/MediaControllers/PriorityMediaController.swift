//
//  PriorityMediaController.swift
//  boringNotch
//
//  Composite media controller over an ordered priority list of sources. It surfaces whichever
//  enabled source is audibly playing, preferring higher-priority sources, and forwards commands to
//  that live source. Generic "Now Playing" is just another entry (kept last by convention); when
//  nothing is live the last shown state is frozen rather than blanked.
//

import AppKit
import Combine
import Foundation

/// The source list is immutable: to change it, MusicManager builds a new composite and swaps it in.
/// MusicManager also owns the children's lifecycles (Now Playing runtime stream, YouTube Music
/// connection) through `sources`.
@MainActor
final class PriorityMediaController: MediaControllerProtocol {

    struct Source {
        let type: MediaControllerType
        let controller: any MediaControllerProtocol
    }

    // MARK: - Source selection (pure)

    /// Precedence rule — strict priority, "prefer whatever is actually playing":
    /// 1. first source that is active AND playing   (highest-priority audible source)
    /// 2. else first source that is active          (highest-priority running/paused source)
    /// 3. else nil                                  (nothing live -> caller freezes last state)
    ///
    /// `active`/`playing` are parallel arrays in priority order. Because generic Now Playing is
    /// pinned last and reports `isActive() == true`, a running app source always outranks it, and a
    /// dedicated controller outranks Now Playing mirroring the same app whenever the app is playing.
    ///
    /// `followed` is the source the user picked while several play: it wins for as long as it is
    /// active and playing, and the rule above applies again once it stops.
    nonisolated static func selectLiveIndex(active: [Bool], playing: [Bool], followed: Int? = nil) -> Int? {
        if let followed, active.indices.contains(followed), active[followed],
           playing.indices.contains(followed), playing[followed] {
            return followed
        }
        for i in active.indices where active[i] && playing.indices.contains(i) && playing[i] { return i }
        for i in active.indices where active[i] { return i }
        return nil
    }

    // MARK: - Published state

    @Published private var playbackState = PlaybackState(bundleIdentifier: "")
    /// Type of the source whose state is currently surfaced (nil until one is live).
    @Published private(set) var liveType: MediaControllerType?
    /// Sources that are playing right now, in priority order.
    @Published private(set) var playingTypes: [MediaControllerType] = []

    /// The source the user picked to follow while several play (nil = priority order).
    var followedType: MediaControllerType? {
        didSet {
            guard followedType != oldValue else { return }
            // A pick is a deliberate switch: no debounce.
            cancelPendingFlip()
            if let desired = currentDesiredIndex() { liveIndex = desired }
            publishCurrentLive()
        }
    }

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    // MARK: - Children (immutable)

    let sources: [Source]
    private var childStates: [PlaybackState]
    private(set) var liveIndex: Int? {
        didSet { liveType = liveIndex.flatMap { sources.indices.contains($0) ? sources[$0].type : nil } }
    }

    private var live: (any MediaControllerProtocol)? {
        guard let i = liveIndex, sources.indices.contains(i) else { return nil }
        return sources[i].controller
    }

    // MARK: - Plumbing

    private var cancellables = Set<AnyCancellable>()
    private var flipTask: Task<Void, Never>?
    /// Debounce so transient app launch/quit/track-change blips don't thrash the source.
    private static let flipDebounce: Duration = .milliseconds(800)

    // MARK: - Init

    /// - Parameter sources: in priority order (earlier == higher). Must be non-empty.
    init(sources: [Source]) {
        self.sources = sources
        self.childStates = sources.map { _ in PlaybackState(bundleIdentifier: "") }
        // Seed the live index from what's currently active. Avoids a debounce-length blank on first display.
        self.liveIndex = Self.selectLiveIndex(
            active: sources.map { $0.controller.isActive() },
            playing: []
        )
        self.liveType = liveIndex.map { sources[$0].type }

        // @Published publishers re-emit their current value to new subscribers, which seeds
        // childStates and triggers the first arbitration.
        for (index, source) in sources.enumerated() {
            source.controller.playbackStatePublisher
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    guard let self, self.childStates.indices.contains(index) else { return }
                    self.childStates[index] = state
                    self.recomputeAndRepublish()
                }
                .store(in: &cancellables)
        }

        // App launch/quit makes app sources go silent without publishing, so observe the workspace
        // directly to notice a chosen app appearing/disappearing.
        let workspace = NSWorkspace.shared.notificationCenter
        Publishers.Merge(
            workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification),
            workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.recomputeAndRepublish() }
        .store(in: &cancellables)
    }

    deinit {
        flipTask?.cancel()
    }

    // MARK: - Arbitration

    private func currentDesiredIndex() -> Int? {
        Self.selectLiveIndex(
            active: sources.map { $0.controller.isActive() },
            playing: childStates.map(\.isPlaying),
            followed: followedType.flatMap { type in sources.firstIndex { $0.type == type } }
        )
    }

    private func updatePlayingTypes() {
        let playing = sources.indices
            .filter { childStates.indices.contains($0) && childStates[$0].isPlaying && sources[$0].controller.isActive() }
            .map { sources[$0].type }
        if playing != playingTypes { playingTypes = playing }
    }

    private func cancelPendingFlip() {
        flipTask?.cancel()
        flipTask = nil
    }

    private func recomputeAndRepublish() {
        updatePlayingTypes()
        guard let desired = currentDesiredIndex() else {
            // Nothing active: keep the last live source (freeze).
            cancelPendingFlip()
            publishCurrentLive()
            return
        }

        if desired == liveIndex {
            cancelPendingFlip()
            publishCurrentLive()
            return
        }

        if liveIndex == nil {
            // Nothing shown yet: adopt the desired source immediately.
            liveIndex = desired
            cancelPendingFlip()
            publishCurrentLive()
            return
        }

        // Promote immediately when the current source is silent and the desired one is playing:
        // silence -> audio cannot thrash, and it honours "prefer whatever is playing".
        if let current = liveIndex, childStates.indices.contains(current), !childStates[current].isPlaying,
           childStates.indices.contains(desired), childStates[desired].isPlaying {
            liveIndex = desired
            cancelPendingFlip()
            publishCurrentLive()
            return
        }

        // Flip between two real sources: schedule once, debounced. Keep showing current until it commits.
        if flipTask == nil {
            flipTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: Self.flipDebounce)
                } catch {
                    return
                }
                guard let self else { return }
                if let desiredNow = self.currentDesiredIndex() {
                    self.liveIndex = desiredNow
                }
                self.flipTask = nil
                self.publishCurrentLive()
            }
        }
        publishCurrentLive()
    }

    private func publishCurrentLive() {
        guard let i = liveIndex, childStates.indices.contains(i) else { return }  // nil -> freeze last shown
        let candidate = childStates[i]
        // Freeze-last also when the live source is contentless: the always-active Now Playing child
        // can momentarily hold an empty state and, because it never reports inactive, a transient blip
        // on a higher-priority source can promote to it. Publishing that would blank the notch over a
        // still-playing track. A genuine pause still carries bundle id + title and publishes normally.
        if candidate.bundleIdentifier.isEmpty && candidate.title.isEmpty { return }
        guard candidate.lastUpdated != .distantPast else { return }
        playbackState = candidate
    }

    // MARK: - MediaControllerProtocol (capabilities reflect the live child)

    var channelPolicy: MediaChannelPolicy { live?.channelPolicy ?? .allSupported }

    /// The composite is always serviceable: even with nothing live it holds the last state.
    func isActive() -> Bool { true }

    func updatePlaybackInfo() async { await live?.updatePlaybackInfo() }
    func forceRefresh() async { await live?.forceRefresh() }

    func play() async { await live?.play() }
    func pause() async { await live?.pause() }
    func togglePlay() async { await live?.togglePlay() }
    func nextTrack() async { await live?.nextTrack() }
    func previousTrack() async { await live?.previousTrack() }
    func seek(to time: Double) async { await live?.seek(to: time) }
    func toggleShuffle() async { await live?.toggleShuffle() }
    func toggleRepeat() async { await live?.toggleRepeat() }
    func setVolume(_ level: Double) async { await live?.setVolume(level) }
    func setFavorite(_ favorite: Bool) async { await live?.setFavorite(favorite) }
}
