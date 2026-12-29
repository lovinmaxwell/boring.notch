//
//  NotchWidgetTile.swift
//  Notchyard
//
//  The content of each small widget on the Widgets workspace.
//

import Defaults
import SwiftUI

struct NotchWidgetTile: View {
    let kind: NotchWidgetKind

    var body: some View {
        Group {
            if kind.isFeatureEnabled {
                content
            } else {
                WidgetTileLayout(symbol: kind.symbol, title: kind.title) {
                    Text("Turn on in Settings")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(8)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .nowPlaying: NowPlayingWidget()
        case .clock: ClockWidget()
        case .nextEvent: NextEventWidget()
        case .weather: WeatherWidget()
        case .todos: TodosWidget()
        case .timer: TimerWidget()
        case .stats: StatsWidget()
        case .clipboard: ClipboardWidget()
        case .shelf: ShelfWidget()
        case .battery: BatteryWidget()
        case .scripts: ScriptsWidget()
        case .cueReader: CueReaderWidget()
        case .shortcuts: ShortcutsWidget()
        case .appVolume: AppVolumeWidget()
        }
    }
}

/// Icon and caption on top, content below: the shared shape of every widget.
struct WidgetTileLayout<Content: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            content
        }
    }
}

private struct NowPlayingWidget: View {
    @ObservedObject private var music = MusicManager.shared

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: music.albumArt)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(music.songTitle.isEmpty ? String(localized: "Not playing") : music.songTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(music.artistName)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                music.togglePlay()
            } label: {
                Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(music.isPlaying ? Text("Pause") : Text("Play"))
        }
        .frame(maxHeight: .infinity)
    }
}

private struct ClockWidget: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 0) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(context.date, format: .dateTime.weekday(.wide).day().month())
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct NextEventWidget: View {
    @State private var event: EventModel?
    @State private var loaded = false

    var body: some View {
        WidgetTileLayout(symbol: "calendar", title: NotchWidgetKind.nextEvent.title) {
            if let event {
                Text(event.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(event.start, format: .relative(presentation: .named))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if loaded {
                Text("Nothing coming up").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .task {
            event = await CalendarManager.shared.nextUpcomingEvent(after: .now, withinDays: 7)
            loaded = true
        }
        .onTapGesture { BoringViewCoordinator.shared.selectTab(.calendar) }
    }
}

private struct WeatherWidget: View {
    @ObservedObject private var weather = WeatherManager.shared

    var body: some View {
        WidgetTileLayout(symbol: weather.currentWeather?.systemIconName ?? "cloud.sun", title: NotchWidgetKind.weather.title) {
            if let current = weather.currentWeather {
                Text(current.temperatureString)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                Text("\(current.condition) · H \(String(format: "%.0f°", current.high)) L \(String(format: "%.0f°", current.low))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(weather.errorMessage ?? String(localized: "Not available"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .onTapGesture { BoringViewCoordinator.shared.selectTab(.weather) }
        .onAppear { weather.refresh() }
    }
}

private struct TodosWidget: View {
    @ObservedObject private var store = TodoStore.shared

    var body: some View {
        let open = store.visible.filter { !$0.completed }
        WidgetTileLayout(symbol: "checklist", title: NotchWidgetKind.todos.title) {
            if let first = open.first {
                Button {
                    store.toggle(first)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "circle")
                        Text(first.title).lineLimit(1)
                    }
                    .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help("Mark as done")
                Text("\(open.count) open")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                Text("All done").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

private struct TimerWidget: View {
    @ObservedObject private var pomodoro = PomodoroManager.shared

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Label(pomodoro.phase.title, systemImage: pomodoro.phase.icon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(pomodoro.formattedRemaining)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            Button {
                pomodoro.toggle()
            } label: {
                Image(systemName: pomodoro.isRunning ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(pomodoro.phase.tint)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pomodoro.isRunning ? Text("Pause timer") : Text("Start timer"))
        }
        .frame(maxHeight: .infinity)
    }
}

private struct StatsWidget: View {
    @ObservedObject private var stats = SystemStatsManager.shared

    var body: some View {
        WidgetTileLayout(symbol: "cpu", title: NotchWidgetKind.stats.title) {
            HStack(spacing: 10) {
                meter("CPU", fraction: stats.cpuUsage.map { $0 / 100 })
                meter("RAM", fraction: stats.memory?.fraction)
            }
        }
        .onAppear { stats.beginObserving() }
        .onDisappear { stats.endObserving() }
    }

    private func meter(_ label: LocalizedStringKey, fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }
}

private struct ClipboardWidget: View {
    @ObservedObject private var store = ClipboardStore.shared

    var body: some View {
        WidgetTileLayout(symbol: "doc.on.clipboard", title: NotchWidgetKind.clipboard.title) {
            if let item = store.items.first {
                Button {
                    ClipboardActionService.copy(item)
                } label: {
                    Text(item.previewText)
                        .font(.system(size: 11))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .help("Copy again")
            } else {
                Text("Nothing copied yet").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ShelfWidget: View {
    @ObservedObject private var shelf = ShelfStateViewModel.shared

    var body: some View {
        WidgetTileLayout(symbol: "tray", title: NotchWidgetKind.shelf.title) {
            Text("^[\(shelf.items.count) file](inflect: true)")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
            Text("Open Shelf")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .onTapGesture { BoringViewCoordinator.shared.selectTab(.shelf) }
    }
}

private struct BatteryWidget: View {
    @ObservedObject private var battery = BatteryStatusViewModel.shared

    var body: some View {
        WidgetTileLayout(symbol: battery.isCharging ? "battery.100percent.bolt" : "battery.75percent",
                         title: NotchWidgetKind.battery.title) {
            Text((Double(battery.levelBattery) / 100).formatted(.percent.precision(.fractionLength(0))))
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(battery.isCharging ? "Charging" : battery.isPluggedIn ? "Plugged in" : "On battery")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}
