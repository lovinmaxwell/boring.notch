//
//  SpotifyQueueSettingsSection.swift
//  boringNotch
//
//  The Spotify queue section of the Media settings.
//

import Defaults
import SwiftUI

struct SpotifyQueueSettingsSection: View {
    @Default(.enableSpotifyQueue) private var isEnabled
    @Default(.spotifyClientID) private var clientID
    @ObservedObject private var queue = SpotifyQueueManager.shared

    @State private var clientIDText = ""

    var body: some View {
        Section {
            Defaults.Toggle(key: .enableSpotifyQueue) {
                Text("Show Spotify queue")
            }
            .settingsSearchAnchor(MediaSettingsView.SearchKey.spotifyQueue)

            if isEnabled {
                switch queue.authState {
                case .authenticated:
                    connected
                case .authenticating:
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                        Text("Waiting for Spotify sign-in in your browser…")
                        Spacer()
                        Button("Cancel") { queue.cancelConnect() }
                    }
                case .unauthenticated, .failed:
                    credentials
                }
            }
        } header: {
            Text("Spotify Queue")
        } footer: {
            Text("Adds a Queue control to the music player that lists Spotify's up next tracks and plays one when clicked. Uses the Spotify Web API (api.spotify.com) with your own Spotify app; the sign-in token is stored in the Keychain. Works with any music source while Spotify is playing. Add the Queue control under Media controls.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear {
            clientIDText = clientID
            Task { await queue.syncAuthState() }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled, queue.authState == .authenticating {
                queue.cancelConnect()
            }
        }
    }

    @ViewBuilder
    private var credentials: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Create an app in the Spotify Developer Dashboard, select Web API, add the redirect URI below, and enter the app's client ID. No client secret is needed.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Link("developer.spotify.com/dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                .font(.caption)
            Text(SpotifyConfig.loopbackRedirectURI)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
        TextField("Client ID", text: $clientIDText)
        if case .failed(let message) = queue.authState {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        }
        Button("Connect in Browser") {
            clientID = clientIDText.trimmingCharacters(in: .whitespacesAndNewlines)
            queue.connect()
        }
        .disabled(clientIDText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var connected: some View {
        HStack {
            Label {
                Text("Connected to Spotify")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            Spacer()
            Button("Disconnect") {
                queue.disconnect()
            }
        }
    }
}
