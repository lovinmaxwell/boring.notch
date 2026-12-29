//
//  NotificationSettingsView.swift
//  boringNotch
//
import AppKit
import Contacts
import Defaults
import SwiftUI

private struct NotificationApp: Identifiable {
    let bundleID: String
    let name: String

    var id: String { bundleID }
}

struct NotificationSettingsView: View {
    @Default(.notificationLiveActivity) private var notificationLiveActivity
    @Default(.notificationsFromAllApps) private var notificationsFromAllApps
    @Default(.notificationAllowedApps) private var allowedApps
    @Default(.notificationDisplayDuration) private var displayDuration
    @Default(.notificationHistoryEnabled) private var notificationHistoryEnabled
    @Default(.messageCardsMessages) private var messageCardsMessages
    @Default(.messageCardsWhatsApp) private var messageCardsWhatsApp
    @Default(.messageCardsContactPhotos) private var messageCardsContactPhotos
    @State private var isAccessibilityAuthorized = true
    @State private var contactsDenied = false

    /// Seconds; 0 keeps the notification until it is dismissed.
    private static let displayDurations: [Double] = [2, 3, 5, 8, 10, 15, 30, 0]

    @MainActor private var selectedApps: [NotificationApp] {
        allowedApps
            .map { NotificationApp(bundleID: $0, name: displayName(for: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .notificationLiveActivity) {
                    Text("Show notifications in the notch")
                }
                .settingsSearchAnchor(SearchKey.showInNotch)
            } footer: {
                Text("Requires \(AccessibilityPermission.displayName). Only visible banners are mirrored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !isAccessibilityAuthorized {
                Section {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: AccessibilityPermission.systemImageName)
                            .font(.title)
                            .foregroundStyle(Color.effectiveAccent)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(AccessibilityPermission.displayName) Required")
                                .font(.headline)
                            Text("Grant \(AccessibilityPermission.displayName) to mirror notification banners.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Grant Access") {
                            Task {
                                let granted = await MediaKeyInterceptor.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
                                isAccessibilityAuthorized = granted
                            }
                        }
                    }
                }
            }

            Section {
                Defaults.Toggle(key: .notificationAutoExpand) {
                    Text("Expand notch on new notification")
                }

                Picker(selection: $displayDuration) {
                    ForEach(Self.displayDurations, id: \.self) { seconds in
                        if seconds == 0 {
                            Text("Until dismissed").tag(seconds)
                        } else {
                            Text("\(Int(seconds)) seconds").tag(seconds)
                        }
                    }
                } label: {
                    Text("Display duration")
                }
            } header: {
                Text("Display")
            } footer: {
                Text("Hovering over a notification pauses the countdown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!notificationLiveActivity)

            Section {
                Defaults.Toggle(key: .notificationsFromAllApps) {
                    Text("From all apps")
                }
                .disabled(!notificationLiveActivity)
                .settingsSearchAnchor(SearchKey.fromAllApps)

                if !notificationsFromAllApps {
                    if selectedApps.isEmpty {
                        Text("No apps selected")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(selectedApps) { app in
                            HStack {
                                appIcon(for: app.bundleID)
                                    .resizable().scaledToFit()
                                    .frame(width: 20, height: 20)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))

                                Text(app.name)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    allowedApps.remove(app.bundleID)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }

                    Button {
                        chooseApplication()
                    } label: {
                        Label("Add Application…", systemImage: "plus")
                    }
                }
            } header: {
                Text("Apps")
            } footer: {
                if !notificationsFromAllApps {
                    Text("Only selected apps are mirrored. Add applications from your Mac; no preset app list is used.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!notificationLiveActivity)

            Section {
                Defaults.Toggle(key: .messageCardsMessages) {
                    Text("Messages: reply, attach and open chat")
                }
                .settingsSearchAnchor(SearchKey.messageCards)

                Defaults.Toggle(key: .messageCardsWhatsApp) {
                    Text("WhatsApp: show messages with an Open Chat button")
                }
                .settingsSearchAnchor(SearchKey.whatsApp)

                Defaults.Toggle(key: .messageCardsContactPhotos) {
                    Text("Sender photos from Contacts")
                }
                .disabled(!messageCardsMessages && !messageCardsWhatsApp)
                .settingsSearchAnchor(SearchKey.contactPhotos)

                if messageCardsContactPhotos && contactsDenied {
                    Text("Contacts access is off. Turn it on in System Settings › Privacy & Security › Contacts.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Message Cards")
            } footer: {
                Text("""
                Shows these apps' notifications with the sender and quick actions, whether or not the apps are selected above. \
                For Messages, Reply, Attach and Open Chat use Apple Events to find the conversation by the name on the banner \
                and send only what you write; macOS asks for permission to control Messages the first time. \
                WhatsApp's notifications are only mirrored; nothing is read from WhatsApp itself. \
                Contacts photos match the sender's name to your contacts on this Mac.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .disabled(!notificationLiveActivity)

            Section {
                Defaults.Toggle(key: .notificationHistoryEnabled) {
                    Text("Show Notifications tab")
                }
                .settingsSearchAnchor(SearchKey.historyTab)

                Button("Clear History", role: .destructive) {
                    SystemNotificationManager.shared.clearHistory()
                }
                .disabled(!notificationHistoryEnabled)
            } header: {
                Text("History")
            } footer: {
                Text("Keeps the notifications mirrored in the notch in a tab until you quit. Nothing is saved to disk.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!notificationLiveActivity)
        }
        .formStyle(.grouped)
        .navigationTitle("Notifications")
        .task {
            isAccessibilityAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
        }
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityAuthorizationChanged)) { notification in
            if let granted = notification.userInfo?["granted"] as? Bool {
                isAccessibilityAuthorized = granted
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                isAccessibilityAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
            }
        }
        .onChange(of: allowedApps) { _, _ in
            SystemNotificationManager.shared.updateFilter()
        }
        .onChange(of: notificationsFromAllApps) { _, _ in
            SystemNotificationManager.shared.updateFilter()
        }
        .onChange(of: messageCardsMessages) { _, _ in
            SystemNotificationManager.shared.updateFilter()
        }
        .onChange(of: messageCardsWhatsApp) { _, _ in
            SystemNotificationManager.shared.updateFilter()
        }
        .onChange(of: messageCardsContactPhotos) { _, enabled in
            guard enabled else { return }
            Task {
                await ContactAvatarManager.shared.requestAccessIfNeeded()
                contactsDenied = CNContactStore.authorizationStatus(for: .contacts) != .authorized
            }
        }
        .task {
            contactsDenied = CNContactStore.authorizationStatus(for: .contacts) != .authorized
        }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedFileTypes = ["app"]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.begin { response in
            guard response == .OK else { return }
            let bundleIDs = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            guard !bundleIDs.isEmpty else { return }
            DispatchQueue.main.async {
                allowedApps.formUnion(bundleIDs)
            }
        }
    }
}

/// LaunchServices + `Bundle(url:)` are too slow to repeat for every app on every render.
@MainActor private var displayNameCache: [String: String] = [:]

@MainActor private func displayName(for bundleID: String) -> String {
    if let cached = displayNameCache[bundleID] { return cached }
    let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        .flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String }
        ?? bundleID
    displayNameCache[bundleID] = name
    return name
}

extension NotificationSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case showInNotch
        case fromAllApps
        case historyTab
        case messageCards
        case whatsApp
        case contactPhotos

        static let tab = SettingsTab.notifications

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showInNotch: .init("Show notifications in the notch")
            case .fromAllApps: .init("From all apps", section: "Apps")
            case .historyTab: .init("Show Notifications tab", section: "History")
            case .messageCards: .init("Messages: reply, attach and open chat", section: "Message Cards")
            case .whatsApp: .init("WhatsApp: show messages with an Open Chat button", section: "Message Cards")
            case .contactPhotos: .init("Sender photos from Contacts", section: "Message Cards")
            }
        }
    }
}
