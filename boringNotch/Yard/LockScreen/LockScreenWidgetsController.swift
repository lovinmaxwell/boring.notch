//
//  LockScreenWidgetsController.swift
//  Notchyard
//
//  Puts the music card and the widget row into lock-screen widget containers.
//  The containers' coordinator shows them only while the screen is locked and
//  "Show notch on lock screen" is on.
//

import Combine
import Defaults
import Foundation

@MainActor
final class LockScreenWidgetsController {
    static let shared = LockScreenWidgetsController()

    private var infoContainer: LockScreenWidgetContainer?
    private var musicContainer: LockScreenWidgetContainer?
    private var cancellables: Set<AnyCancellable> = []
    private var state: State?

    private struct State: Equatable {
        var showsInfoRow: Bool
        var showsMusicCard: Bool
        var side: LockScreenWidgetSide
    }

    private init() {}

    func start() {
        guard infoContainer == nil else { return }

        // The row only displays; the card's buttons must take clicks.
        let info = LockScreenWidgetContainer(allowsInteraction: false)
        let music = LockScreenWidgetContainer(allowsInteraction: true)
        infoContainer = info
        musicContainer = music
        // Start hidden; apply() decides.
        info.setEnabled(false)
        music.setEnabled(false)

        info.configure(
            cornerRadius: LockScreenWidgetStyle.cornerRadius,
            frame: { [weak self] context in self?.frames(in: context).infoRow ?? .zero }
        ) {
            LockScreenInfoRow()
        }
        music.configure(
            cornerRadius: LockScreenWidgetStyle.cornerRadius,
            frame: { [weak self] context in self?.frames(in: context).musicCard ?? .zero }
        ) {
            LockScreenMusicCard()
        }

        Defaults.publisher(
            keys: .showOnLockScreen, .lockScreenMusicCard, .lockScreenInfoRow, .lockScreenInfoClock,
            .lockScreenInfoBattery, .lockScreenInfoNextEvent, .lockScreenWidgetSide,
            .lockScreenHidePrivateDetails,
            options: []
        )
        .sink { [weak self] _ in Task { @MainActor in self?.apply() } }
        .store(in: &cancellables)

        MusicManager.shared.$isPlayerIdle
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.apply() } }
            .store(in: &cancellables)

        LockScreenInfoHooks.shared.$items
            .map(\.isEmpty)
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.apply() } }
            .store(in: &cancellables)

        apply()
    }

    func stop() {
        cancellables.removeAll()
        infoContainer?.dismiss()
        musicContainer?.dismiss()
        infoContainer = nil
        musicContainer = nil
        state = nil
    }

    private func apply() {
        let settings = LockScreenWidgetSettings.current
        let slots = LockScreenWidgetRules.infoSlots(
            settings, hasBattery: LockScreenInfoRow.hasBattery, extras: LockScreenInfoHooks.shared.items
        )
        let newState = State(
            showsInfoRow: LockScreenWidgetRules.showsInfoRow(settings, slots: slots),
            showsMusicCard: LockScreenWidgetRules.showsMusicCard(settings, hasTrack: !MusicManager.shared.isPlayerIdle),
            side: settings.side
        )
        guard newState != state else { return }
        state = newState
        // Each call refreshes every container, so set both first and let the last one show them.
        infoContainer?.setEnabled(newState.showsInfoRow)
        musicContainer?.setEnabled(newState.showsMusicCard)
    }

    private func frames(in context: LockScreenWidgetContext) -> LockScreenWidgetLayout.Frames {
        guard let state else { return .init() }
        return LockScreenWidgetLayout.frames(
            in: context.frame,
            side: state.side,
            showsInfoRow: state.showsInfoRow,
            showsMusicCard: state.showsMusicCard
        )
    }
}
