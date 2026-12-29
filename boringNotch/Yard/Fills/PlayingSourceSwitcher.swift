//
//  PlayingSourceSwitcher.swift
//  Notchyard
//
//  When two media sources play at once, a small button in the player picks which one the
//  notch follows.
//

import SwiftUI

extension MusicManager {
    /// The source to follow after `current` among the playing ones, wrapping round.
    nonisolated static func nextPlayingSource(
        after current: MediaControllerType?, in playing: [MediaControllerType]
    ) -> MediaControllerType? {
        guard playing.count > 1 else { return nil }
        let index = current.flatMap { playing.firstIndex(of: $0) } ?? -1
        return playing[(index + 1) % playing.count]
    }
}

struct PlayingSourceSwitcher: View {
    static let width: CGFloat = 96

    @ObservedObject private var musicManager = MusicManager.shared

    static func isShown(_ musicManager: MusicManager) -> Bool {
        musicManager.playingSourceTypes.count > 1
    }

    var body: some View {
        if Self.isShown(musicManager) {
            Button {
                musicManager.followNextPlayingSource()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.left.arrow.right")
                    Text(musicManager.effectiveMediaController?.localizedString ?? "")
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: Self.width - 12)
            }
            .buttonStyle(.plain)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.gray)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.1)))
            .help(Text("Several players are playing. Click to follow the next one."))
            .accessibilityLabel(Text("Follow the next playing player"))
        }
    }
}
