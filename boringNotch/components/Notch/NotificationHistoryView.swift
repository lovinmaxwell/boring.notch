//
//  NotificationHistoryView.swift
//  boringNotch
//
//  Notifications tab (PR 899): the banners mirrored in the notch during this session,
//  newest first. Tapping one marks it read and opens its app.
//

import SwiftUI

struct NotificationHistoryView: View {
    @ObservedObject private var manager = SystemNotificationManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            if manager.history.isEmpty {
                Text("No notifications yet")
                    .font(.subheadline)
                    .foregroundStyle(Color(white: 0.65))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(manager.history) { entry in
                            NotificationHistoryRow(entry: entry) {
                                open(entry)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.visible)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "bell.fill")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.9))
            Text("Notifications")
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(.white)

            Spacer()

            if !manager.history.isEmpty {
                Button("Mark All Read") {
                    manager.markAllRead()
                }
                .disabled(!manager.history.contains { !$0.isRead })

                Button("Clear") {
                    manager.clearHistory()
                }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func open(_ entry: NotificationHistoryEntry) {
        manager.markRead(entry.id)
        Task {
            _ = await manager.open(entry.notification)
        }
    }
}

private struct NotificationHistoryRow: View {
    let entry: NotificationHistoryEntry
    let action: () -> Void

    private var notification: SystemNotification { entry.notification }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                NotificationSourceIcon(bundleID: notification.bundleID, size: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(notification.appName ?? String(localized: "Notification"))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(notification.receivedAt, style: .relative)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }

                    if let title = notification.title, title != notification.appName {
                        Text(title)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }

                    if let body = notification.body ?? notification.subtitle {
                        Text(body)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(entry.isRead ? Color.white.opacity(0.05) : Color.effectiveAccent.opacity(0.18))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(notification.appName ?? "App") notification")
        .accessibilityHint("Opens \(notification.appName ?? "the app")")
    }
}
