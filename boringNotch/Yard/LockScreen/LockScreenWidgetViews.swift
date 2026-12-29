//
//  LockScreenWidgetViews.swift
//  Notchyard
//
//  The music card and the widget row shown on the lock screen. The `…View` types take plain
//  values (and are what the snapshots render); the wrappers feed them live data.
//

import AppKit
import Defaults
import SwiftUI

enum LockScreenWidgetStyle {
    static let cornerRadius: CGFloat = 22
}

/// Dark translucent plate that stays readable on any wallpaper.
private struct LockScreenWidgetPlate: View {
    var body: some View {
        RoundedRectangle(cornerRadius: LockScreenWidgetStyle.cornerRadius, style: .continuous)
            .fill(Color.black.opacity(0.45))
            .overlay(
                RoundedRectangle(cornerRadius: LockScreenWidgetStyle.cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
    }
}

// MARK: - Music card

struct LockScreenMusicCardView: View {
    let display: LockScreenMusicDisplay
    let artwork: NSImage?
    let isPlaying: Bool
    var onPrevious: () -> Void = {}
    var onPlayPause: () -> Void = {}
    var onNext: () -> Void = {}

    var body: some View {
        HStack(spacing: 14) {
            artworkView
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(display.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    if !display.artist.isEmpty {
                        Text(display.artist)
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 26) {
                    controlButton("backward.fill", size: 15, label: Text("Previous track"), action: onPrevious)
                    controlButton(isPlaying ? "pause.fill" : "play.fill", size: 20,
                                  label: isPlaying ? Text("Pause") : Text("Play"), action: onPlayPause)
                    controlButton("forward.fill", size: 15, label: Text("Next track"), action: onNext)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .foregroundStyle(.white)
        .frame(width: LockScreenWidgetLayout.musicCardSize.width,
               height: LockScreenWidgetLayout.musicCardSize.height)
        .background(LockScreenWidgetPlate())
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var artworkView: some View {
        if display.showsArtwork, let artwork {
            Image(nsImage: artwork)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                Color.white.opacity(0.12)
                Image(systemName: "music.note")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private func controlButton(_ symbol: String, size: CGFloat, label: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The music card fed by the current player.
struct LockScreenMusicCard: View {
    @ObservedObject private var music = MusicManager.shared
    @Default(.lockScreenHidePrivateDetails) private var hidePrivateDetails

    var body: some View {
        LockScreenMusicCardView(
            display: LockScreenWidgetRules.musicDisplay(
                title: music.songTitle, artist: music.artistName, hidePrivateDetails: hidePrivateDetails
            ),
            artwork: hidePrivateDetails ? nil : music.albumArt,
            isPlaying: music.isPlaying,
            onPrevious: { music.previousTrack() },
            onPlayPause: { music.togglePlay() },
            onNext: { music.nextTrack() }
        )
    }
}

// MARK: - Widget row

struct LockScreenInfoRowView: View {
    let slots: [LockScreenInfoSlot]
    let date: Date
    /// 0...100, nil when the Mac has no battery.
    let batteryLevel: Int?
    let isCharging: Bool
    /// nil when there is no upcoming event (or none could be read).
    let event: LockScreenEventDisplay?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                if index > 0 {
                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 1, height: 30)
                }
                chip(for: slot)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .foregroundStyle(.white)
        .frame(width: LockScreenWidgetLayout.infoRowSize.width,
               height: LockScreenWidgetLayout.infoRowSize.height)
        .background(LockScreenWidgetPlate())
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func chip(for slot: LockScreenInfoSlot) -> some View {
        switch slot {
        case .clock:
            chipLayout(
                Text(date, format: .dateTime.hour().minute()),
                Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
            )
        case .battery:
            chipLayout(
                Text(batteryText),
                Text(isCharging ? "Charging" : "Battery"),
                symbol: batterySymbol
            )
        case .nextEvent:
            if let event {
                chipLayout(
                    Text(event.start, format: .dateTime.hour().minute()),
                    Text(event.title ?? String(localized: "Next event")),
                    symbol: "calendar"
                )
            } else {
                chipLayout(Text("—"), Text("No events"), symbol: "calendar")
            }
        case .extra(let item):
            chipLayout(Text(item.text), Text(item.detail ?? ""), symbol: item.symbol)
        }
    }

    private func chipLayout(_ value: Text, _ caption: Text, symbol: String? = nil) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
                value
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            }
            caption
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
        }
        .padding(.horizontal, 4)
    }

    private var batteryText: String {
        guard let batteryLevel else { return "—" }
        return (Double(batteryLevel) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    private var batterySymbol: String {
        if isCharging { return "battery.100percent.bolt" }
        switch batteryLevel ?? 0 {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

/// Reads the next event from the calendars chosen in Calendar settings.
@MainActor
final class LockScreenNextEventModel: ObservableObject {
    @Published private(set) var event: EventModel?

    func refreshLoop() async {
        while !Task.isCancelled {
            if Defaults[.lockScreenInfoNextEvent] {
                event = await CalendarManager.shared.nextUpcomingEvent(after: .now, withinDays: 7)
            } else {
                event = nil
            }
            try? await Task.sleep(for: .seconds(300))
        }
    }
}

/// The widget row fed by live data.
struct LockScreenInfoRow: View {
    @ObservedObject private var battery = BatteryStatusViewModel.shared
    @ObservedObject private var hooks = LockScreenInfoHooks.shared
    @StateObject private var nextEvent = LockScreenNextEventModel()
    @Default(.lockScreenInfoClock) private var clock
    @Default(.lockScreenInfoBattery) private var showsBattery
    @Default(.lockScreenInfoNextEvent) private var showsNextEvent
    @Default(.lockScreenHidePrivateDetails) private var hidePrivateDetails

    static var hasBattery: Bool {
        let battery = BatteryStatusViewModel.shared
        return battery.maxCapacity != nil || battery.levelBattery > 0
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            LockScreenInfoRowView(
                slots: LockScreenWidgetRules.infoSlots(
                    LockScreenWidgetSettings.current, hasBattery: Self.hasBattery, extras: hooks.items
                ),
                date: context.date,
                batteryLevel: Self.hasBattery ? Int(battery.levelBattery.rounded()) : nil,
                isCharging: battery.isCharging,
                event: nextEvent.event.map {
                    LockScreenWidgetRules.eventDisplay(
                        title: $0.title, start: $0.start, hidePrivateDetails: hidePrivateDetails
                    )
                }
            )
        }
        .task { await nextEvent.refreshLoop() }
    }
}
