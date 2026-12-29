//
//  PlaylistPicker.swift
//  boringNotch
//
//  Playlists on Home, added by link in Settings > Spotify.
//

import Defaults
import SwiftUI

struct PlaylistPicker: View {
    @ObservedObject private var library = SpotifyLibrary.shared
    @Default(.spotifyAdded) private var playlists

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Playlists")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
            if let error = library.playError {
                Text(error).font(.caption2).foregroundStyle(.orange).padding(.horizontal, 6)
            }
            if playlists.isEmpty { empty } else { list }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task { await library.refreshIfNeeded() }
    }

    private var list: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 2) {
                ForEach(playlists) { playlist in
                    PlaylistRow(playlist: playlist, isStarting: library.startingURI == playlist.uri) { library.play(playlist) }
                }
            }
            .padding(.bottom, 8)
        }
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
            }
        }
    }

    private var empty: some View {
        Text("Add playlists, albums or artists by link in Settings > Spotify.")
            .font(.caption)
            .foregroundStyle(.gray)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PlaylistRow: View {
    let playlist: SpotifyPlaylist
    let isStarting: Bool
    let onPlay: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 8) {
                PlaylistCover(url: playlist.imageURL)
                    .overlay {
                        if isHovering || isStarting {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black.opacity(0.5))
                            Image(systemName: isStarting ? "waveform" : "play.fill")
                                .font(.caption)
                                .foregroundStyle(.white)
                                .symbolEffect(.variableColor.iterative, isActive: isStarting)
                        }
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(playlist.name).font(.callout.weight(.medium)).foregroundStyle(.white)
                    Text(playlist.detail).font(.caption2).foregroundStyle(.gray)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(isHovering ? 0.12 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.24), value: isHovering)
        .animation(.smooth(duration: 0.24), value: isStarting)
        .accessibilityLabel("Play \(playlist.name)")
    }
}

struct PlaylistCover: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Rectangle().fill(.gray.opacity(0.25))
                    .overlay { Image(systemName: "music.note.list").font(.caption2).foregroundStyle(.gray) }
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
