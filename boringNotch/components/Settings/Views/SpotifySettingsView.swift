//
//  SpotifySettingsView.swift
//  boringNotch
//
//  Playlists, albums and artists added by link, to start from the music player.
//

import Defaults
import SwiftUI

struct SpotifySettings: View {
    @ObservedObject private var library = SpotifyLibrary.shared
    @Default(.spotifyAdded) private var added
    @State private var link = ""
    @State private var linkError: String?
    @State private var isAdding = false

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showPlaylistButton) { Text("Show playlist button on Home") }
                    .disabled(!SpotifyLibrary.isInstalled)
                    .settingsSearchAnchor(SearchKey.showPlaylistButton)
            } footer: {
                Text(SpotifyLibrary.isInstalled
                    ? "The button opens your playlists next to the music player. Spotify plays them, so macOS asks once whether the notch may control Spotify."
                    : "Install the Spotify app to use playlists.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Section {
                HStack {
                    TextField("Link", text: $link, prompt: Text("https://open.spotify.com/playlist/…"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Button("Add", action: add).disabled(link.isEmpty || isAdding)
                }
                .settingsSearchAnchor(SearchKey.addByLink)
                if let linkError { Text(linkError).font(.caption).foregroundStyle(.orange) }
                ForEach(added) { playlist in
                    HStack {
                        PlaylistCover(url: playlist.imageURL)
                        VStack(alignment: .leading) {
                            Text(playlist.name)
                            Text(playlist.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove", systemImage: "trash") { added.removeAll { $0.uri == playlist.uri } }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Add by link")
            } footer: {
                Text("For playlists, albums and artists. In Spotify, choose Share > Copy link. Names and covers come from open.spotify.com.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
        .accentColor(.effectiveAccent)
        .navigationTitle("Spotify")
        .task { await library.refreshIfNeeded() }
    }

    private func add() {
        guard !isAdding, !link.isEmpty else { return }
        isAdding = true
        linkError = nil
        Task {
            do {
                try await library.add(link)
                link = ""
            } catch {
                linkError = error.localizedDescription
            }
            isAdding = false
        }
    }
}

extension SpotifySettings {
    enum SearchKey: String, SettingsSearchKey {
        case showPlaylistButton
        case addByLink

        static let tab = SettingsTab.spotify

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showPlaylistButton: .init("Show playlist button on Home", keywords: ["Spotify", "Playlists"])
            case .addByLink: .init("Add by link", section: "Add by link", keywords: ["Spotify", "Playlist", "Album", "Artist"])
            }
        }
    }
}
