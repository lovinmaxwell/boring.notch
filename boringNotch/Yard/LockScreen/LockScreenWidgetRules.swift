//
//  LockScreenWidgetRules.swift
//  Notchyard
//
//  What the lock-screen widgets show, what they hide while private details are off,
//  and where they sit. Pure value logic so it can be tested without a locked screen.
//

import AppKit
import Foundation

/// An extra entry for the lock-screen widget row, published by another feature through
/// `LockScreenInfoHooks` (for example AI agent usage).
struct LockScreenInfoItem: Identifiable, Equatable {
    let id: String
    let symbol: String
    let text: String
    var detail: String?
    /// Hidden while "Hide private details" is on.
    var isPrivate: Bool
}

/// One chip in the widget row.
enum LockScreenInfoSlot: Identifiable, Equatable {
    case clock
    case battery
    case nextEvent
    case extra(LockScreenInfoItem)

    var id: String {
        switch self {
        case .clock: "clock"
        case .battery: "battery"
        case .nextEvent: "nextEvent"
        case .extra(let item): "extra.\(item.id)"
        }
    }
}

/// What the music card may reveal.
struct LockScreenMusicDisplay: Equatable {
    let title: String
    let artist: String
    let showsArtwork: Bool
}

/// What the next-event chip may reveal. `title` is nil when it is hidden.
struct LockScreenEventDisplay: Equatable {
    let title: String?
    let start: Date
}

enum LockScreenWidgetRules {
    /// The row holds at most this many chips; more would not fit its width.
    static let maximumInfoSlots = 4

    /// The widgets are only ever shown together with the notch on the lock screen.
    static func showsMusicCard(_ settings: LockScreenWidgetSettings, hasTrack: Bool) -> Bool {
        settings.showOnLockScreen && settings.musicCard && hasTrack
    }

    static func showsInfoRow(_ settings: LockScreenWidgetSettings, slots: [LockScreenInfoSlot]) -> Bool {
        settings.showOnLockScreen && settings.infoRow && !slots.isEmpty
    }

    /// The chips of the widget row, in order: clock, battery, next event, then extras.
    /// Private extras are dropped while private details are hidden.
    static func infoSlots(
        _ settings: LockScreenWidgetSettings,
        hasBattery: Bool,
        extras: [LockScreenInfoItem]
    ) -> [LockScreenInfoSlot] {
        var slots: [LockScreenInfoSlot] = []
        if settings.clock { slots.append(.clock) }
        if settings.battery && hasBattery { slots.append(.battery) }
        if settings.nextEvent { slots.append(.nextEvent) }
        for item in extras where !(item.isPrivate && settings.hidePrivateDetails) {
            slots.append(.extra(item))
        }
        return Array(slots.prefix(maximumInfoSlots))
    }

    static func musicDisplay(title: String, artist: String, hidePrivateDetails: Bool) -> LockScreenMusicDisplay {
        if hidePrivateDetails {
            return LockScreenMusicDisplay(title: String(localized: "Now playing"), artist: "", showsArtwork: false)
        }
        let shownTitle = title.isEmpty ? String(localized: "Now playing") : title
        return LockScreenMusicDisplay(title: shownTitle, artist: artist, showsArtwork: true)
    }

    static func eventDisplay(title: String, start: Date, hidePrivateDetails: Bool) -> LockScreenEventDisplay {
        LockScreenEventDisplay(title: hidePrivateDetails || title.isEmpty ? nil : title, start: start)
    }
}

/// Where the widgets go: a column on the chosen side, centred vertically, the widget row
/// above the music card. Frames are in AppKit screen coordinates (y up).
enum LockScreenWidgetLayout {
    static let musicCardSize = CGSize(width: 320, height: 104)
    static let infoRowSize = CGSize(width: 320, height: 64)
    static let edgeInset: CGFloat = 56
    static let spacing: CGFloat = 14

    struct Frames: Equatable {
        var infoRow: NSRect?
        var musicCard: NSRect?
    }

    static func frames(
        in screenFrame: NSRect,
        side: LockScreenWidgetSide,
        showsInfoRow: Bool,
        showsMusicCard: Bool
    ) -> Frames {
        let sizes = [showsInfoRow ? infoRowSize : nil, showsMusicCard ? musicCardSize : nil]
        let shown = sizes.compactMap { $0 }
        guard !shown.isEmpty else { return Frames() }

        let total = shown.reduce(0) { $0 + $1.height } + spacing * CGFloat(shown.count - 1)
        var top = screenFrame.midY + total / 2
        var frames: [NSRect?] = []
        for size in sizes {
            guard let size else {
                frames.append(nil)
                continue
            }
            let x = side == .left
                ? screenFrame.minX + edgeInset
                : screenFrame.maxX - edgeInset - size.width
            let frame = NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
            frames.append(frame)
            top = frame.minY - spacing
        }
        return Frames(infoRow: frames[0], musicCard: frames[1])
    }
}

/// Lets other features add a chip to the lock-screen widget row (for example AI agent usage).
/// Items appear only while the user has the widget row turned on; private items are dropped
/// while "Hide private details" is on.
@MainActor
final class LockScreenInfoHooks: ObservableObject {
    static let shared = LockScreenInfoHooks()

    @Published private(set) var items: [LockScreenInfoItem] = []

    func set(_ item: LockScreenInfoItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
        }
    }

    func remove(id: String) {
        items.removeAll { $0.id == id }
    }
}
