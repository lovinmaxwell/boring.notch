//
//  LastFMSettingsSection.swift
//  boringNotch
//
//  The last.fm scrobbling section of the Media settings.
//

import AppKit
import Defaults
import SwiftUI

struct LastFMSettingsSection: View {
    @Default(.lastFmEnabled) private var isEnabled
    @ObservedObject private var lastFM = LastFMManager.shared

    @State private var apiKey = ""
    @State private var apiSecret = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        Section {
            Defaults.Toggle(key: .lastFmEnabled) {
                Text("Scrobble to last.fm")
            }
            .settingsSearchAnchor(MediaSettingsView.SearchKey.lastFMScrobbling)

            if isEnabled {
                if lastFM.isAuthenticated {
                    signedIn
                } else if let url = lastFM.pendingAuthorizationURL {
                    awaitingApproval(url)
                } else {
                    credentials
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        } header: {
            Text("last.fm Scrobbling")
        } footer: {
            Text("Sends the tracks you listen to to last.fm. Uses your own last.fm API account; the API key, shared secret and session are stored in the Keychain.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear {
            apiKey = lastFM.apiKey
            apiSecret = lastFM.apiSecret
        }
    }

    @ViewBuilder
    private var credentials: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Create an API account at last.fm and enter its API key and shared secret.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Link("last.fm/api/account", destination: URL(string: "https://www.last.fm/api/account")!)
                .font(.caption)
        }
        TextField("API key", text: $apiKey)
        SecureField("Shared secret", text: $apiSecret)
        Button("Authorize in Browser") {
            run {
                let url = try await lastFM.beginAuthorization(apiKey: apiKey, apiSecret: apiSecret)
                NSWorkspace.shared.open(url)
            }
        }
        .disabled(isWorking || apiKey.isEmpty || apiSecret.isEmpty)
    }

    @ViewBuilder
    private func awaitingApproval(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Allow access on the last.fm page that opened in your browser, then complete the sign-in here.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Link("Open the last.fm authorization page again", destination: url)
                .font(.caption)
        }
        HStack {
            Button("Complete Sign-in") {
                run { try await lastFM.completeAuthorization() }
            }
            .disabled(isWorking)
            Button("Cancel") {
                errorMessage = nil
                lastFM.cancelAuthorization()
            }
        }
    }

    @ViewBuilder
    private var signedIn: some View {
        HStack {
            Label {
                if let username = lastFM.username {
                    Text("Signed in as \(username)")
                } else {
                    Text("Signed in")
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            Spacer()
            Button("Sign Out") {
                errorMessage = nil
                lastFM.signOut()
                apiKey = ""
                apiSecret = ""
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        errorMessage = nil
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                try await operation()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
