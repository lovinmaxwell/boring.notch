//
//  BrowserBridgeSettingsSection.swift
//  boringNotch
//
//  Pairing and status for the "YouTube Music (Browser)" source. Shown only while that
//  source is selected, since the bridge only runs then.
//

import AppKit
import Defaults
import SwiftUI

struct BrowserBridgeSettingsSection: View {
    @Default(.browserBridgePort) private var port
    @State private var portText = ""
    @State private var token: String?
    @State private var isTokenVisible = false
    @State private var isConnected = false
    @State private var extensionIdentifier: String?
    @State private var showAdvanced = false

    var body: some View {
        Section {
            HStack(spacing: 8) {
                Circle()
                    .fill(isConnected ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isConnected ? "Browser extension connected" : "Waiting for the browser extension")
                    if isConnected, let extensionIdentifier {
                        Text(extensionIdentifier)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else if !isConnected {
                        Text("Paste the pairing token into the extension's options, then open music.youtube.com.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            LabeledContent("Pairing token") {
                HStack(spacing: 6) {
                    if let token {
                        Text(isTokenVisible ? token : String(repeating: "•", count: 16))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(isTokenVisible ? "Hide" : "Show") { isTokenVisible.toggle() }
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(token, forType: .string)
                        }
                    } else {
                        Text("Unavailable")
                            .foregroundStyle(.secondary)
                    }
                    Button("Regenerate") { regenerateToken() }
                }
            }

            Link("Get the browser extension", destination: BrowserBridgeConfiguration.extensionSourceURL)

            DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                LabeledContent("Port") {
                    HStack {
                        TextField("Port", text: $portText)
                            .frame(width: 80)
                            .multilineTextAlignment(.trailing)
                            .onSubmit(applyPort)
                        Button("Apply", action: applyPort)
                            .disabled(validPort == nil || validPort == port)
                    }
                }
                if validPort == nil {
                    Text("Enter a port from 1024 to 65535.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Only change this if the default port is already in use, and enter the same port in the extension's options.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Browser Extension")
        } footer: {
            Text("While this source is selected, Boring Notch listens on 127.0.0.1 only and accepts a browser extension only when it presents this pairing token. Regenerating the token disconnects the extension until you paste the new one.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onReceive(NotificationCenter.default.publisher(for: .browserBridgeConnectionChanged)) { _ in
            refresh()
        }
        .onAppear {
            portText = String(port)
            token = BrowserBridgePairing.token()
            refresh()
        }
    }

    private var validPort: Int? {
        guard let value = Int(portText), BrowserBridgeConfiguration.validPorts.contains(value) else { return nil }
        return value
    }

    private func applyPort() {
        guard let validPort else { return }
        // MusicManager observes this key and rebinds the listener.
        port = validPort
    }

    private func regenerateToken() {
        guard let newToken = BrowserBridgePairing.regenerate() else { return }
        token = newToken
        MusicManager.shared.browserBridgeTokenDidChange(newToken)
    }

    private func refresh() {
        isConnected = MusicManager.shared.isActiveControllerLive
        Task { extensionIdentifier = await MusicManager.shared.connectedBrowserExtensionIdentifier }
    }
}
