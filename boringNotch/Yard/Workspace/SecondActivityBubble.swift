//
//  SecondActivityBubble.swift
//  Notchyard
//
//  When two or more live activities run at once, a small round bubble beside the closed
//  notch shows the next one in the stack (swipe the notch to bring it forward).
//

import Defaults
import SwiftUI

extension Defaults.Keys {
    static let showSecondActivityBubble = Key<Bool>("showSecondActivityBubble", default: false)
}

extension LiveActivityItem {
    /// A glyph that stands for the activity in the bubble.
    var bubbleSymbol: String {
        switch self {
        case .notification: "bell.fill"
        case .meeting: "video.fill"
        case .eyeBreak: "eye.fill"
        case .microphone: "mic.fill"
        case .music: "music.note"
        case .pomodoro: "timer"
        case .countdown: "timer"
        case .keepAwake: "cup.and.saucer.fill"
        case .agents: "terminal.fill"
        case .extensionActivity: "puzzlepiece.extension.fill"
        }
    }
}

enum SecondActivityBubble {
    /// The activity the bubble shows: the one after the selected one, wrapping around.
    /// nil when fewer than two activities run.
    static func item(in items: [LiveActivityItem], selectedIndex: Int) -> LiveActivityItem? {
        guard items.count > 1 else { return nil }
        let selected = min(max(selectedIndex, 0), items.count - 1)
        return items[(selected + 1) % items.count]
    }
}

struct SecondActivityBubbleView: View {
    let item: LiveActivityItem
    let diameter: CGFloat
    @ObservedObject private var music = MusicManager.shared
    @ObservedObject private var pomodoro = PomodoroManager.shared

    var body: some View {
        ZStack {
            Circle().fill(.black)
            switch item {
            case .music:
                Image(nsImage: music.albumArt)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: diameter - 8, height: diameter - 8)
                    .clipShape(Circle())
            case .pomodoro:
                Circle()
                    .trim(from: 0, to: pomodoro.progress)
                    .stroke(pomodoro.phase.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(5)
                Image(systemName: "timer")
                    .font(.system(size: diameter * 0.32, weight: .semibold))
                    .foregroundStyle(.white)
            default:
                Image(systemName: item.bubbleSymbol)
                    .font(.system(size: diameter * 0.38, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Another live activity is running")
    }
}
