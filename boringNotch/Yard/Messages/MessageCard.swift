//
//  MessageCard.swift
//  Notchyard
//
//  Which mirrored notifications become message cards, what a card shows,
//  and the links that open the conversation. Pure logic, no app state
//  beyond the settings passed in.
//

import Defaults
import Foundation

/// A chat app whose notifications can be shown as message cards.
enum MessageApp: String, CaseIterable, Sendable {
    case messages
    case whatsApp

    static let messagesBundleID = "com.apple.MobileSMS"
    /// The current native app, then the older Electron app.
    static let whatsAppBundleIDs = ["net.whatsapp.WhatsApp", "desktop.WhatsApp"]

    var bundleIDs: [String] {
        switch self {
        case .messages: [Self.messagesBundleID]
        case .whatsApp: Self.whatsAppBundleIDs
        }
    }

    var displayName: String {
        switch self {
        case .messages: "Messages"
        case .whatsApp: "WhatsApp"
        }
    }

    var settingsKey: Defaults.Key<Bool> {
        switch self {
        case .messages: .messageCardsMessages
        case .whatsApp: .messageCardsWhatsApp
        }
    }

    var isEnabled: Bool { Defaults[settingsKey] }

    /// The chat app a notification came from, or nil. Messages is matched by
    /// bundle ID only (its name is localized); WhatsApp's name is the same
    /// everywhere, so it also matches when the bundle ID could not be resolved.
    static func source(bundleID: String?, appName: String?) -> MessageApp? {
        if let bundleID {
            if bundleID.caseInsensitiveCompare(messagesBundleID) == .orderedSame { return .messages }
            if whatsAppBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) {
                return .whatsApp
            }
            return nil
        }
        guard let appName else { return nil }
        return MessageCardText.cleaned(appName).caseInsensitiveCompare("WhatsApp") == .orderedSame
            ? .whatsApp : nil
    }

    /// Bundle IDs the notification watcher must mirror for the enabled apps.
    static func bundleIDs(enabled: Set<MessageApp>) -> Set<String> {
        Set(enabled.flatMap(\.bundleIDs))
    }

    static var enabledApps: Set<MessageApp> {
        Set(allCases.filter(\.isEnabled))
    }
}

/// What a message card shows, read from the banner's text.
struct MessageCardContent: Equatable, Sendable {
    let app: MessageApp
    /// The sender whose photo or monogram is shown.
    let sender: String
    /// The group the message was sent to, when the banner names one.
    let group: String?
    let text: String?
    /// The banner's title, the conversation's name as the app lists it.
    let conversation: String
    /// The banner's subtitle, a second name the conversation may go by.
    let subtitle: String?

    /// Nil when the banner names nobody, e.g. with message previews hidden.
    init?(app: MessageApp, title: String?, subtitle: String?, body: String?) {
        let title = title.map(MessageCardText.cleaned) ?? ""
        guard !title.isEmpty,
              title.caseInsensitiveCompare(app.displayName) != .orderedSame
        else { return nil }
        self.app = app
        conversation = title
        self.subtitle = subtitle.map(MessageCardText.cleaned).flatMap { $0.isEmpty ? nil : $0 }
        text = body.map(MessageCardText.cleaned).flatMap { $0.isEmpty ? nil : $0 }

        switch app {
        case .messages:
            sender = title
            group = nil
        case .whatsApp:
            // Group messages read "Sender @ Group"; people who are not in
            // the address book carry a "~" before their name.
            let parts = title.components(separatedBy: " @ ")
            if parts.count == 2,
               !parts[0].trimmingCharacters(in: .whitespaces).isEmpty,
               !parts[1].trimmingCharacters(in: .whitespaces).isEmpty {
                sender = MessageCardText.withoutUnsavedMarker(parts[0])
                group = parts[1].trimmingCharacters(in: .whitespaces)
            } else {
                sender = MessageCardText.withoutUnsavedMarker(title)
                group = nil
            }
        }
    }

    /// The card for a mirrored notification, or nil when it came from an
    /// app whose message cards are off, or names no sender.
    static func card(
        for notification: SystemNotification,
        enabledApps: Set<MessageApp> = MessageApp.enabledApps
    ) -> MessageCardContent? {
        guard let app = MessageApp.source(bundleID: notification.bundleID, appName: notification.appName),
              enabledApps.contains(app)
        else { return nil }
        return MessageCardContent(
            app: app,
            title: notification.title,
            subtitle: notification.subtitle,
            body: notification.body
        )
    }

    /// The international phone number in the title, digits only, when the
    /// sender is shown as a number (not saved in the address book). Never for
    /// a group: that would open a private chat instead.
    var senderPhoneDigits: String? {
        guard group == nil else { return nil }
        return MessageCardText.internationalPhoneDigits(sender)
    }
}

enum MessageCardText {
    private static let bidiControls: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "\u{200E}\u{200F}\u{FEFF}")
        set.insert(charactersIn: "\u{2066}"..."\u{2069}")
        set.insert(charactersIn: "\u{202A}"..."\u{202E}")
        return set
    }()

    /// Removes the invisible direction marks apps wrap names and numbers in.
    static func cleaned(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.filter { !bidiControls.contains($0) }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func withoutUnsavedMarker(_ value: String) -> String {
        var name = value.trimmingCharacters(in: .whitespaces)
        while name.hasPrefix("~") {
            name.removeFirst()
            name = name.trimmingCharacters(in: .whitespaces)
        }
        return name
    }

    /// Digits of a number written with its country code ("+44 20 7946 0958").
    /// A number without one would need a guessed country, and a wrong guess
    /// opens a stranger's chat, so those return nil.
    static func internationalPhoneDigits(_ value: String) -> String? {
        let value = cleaned(value)
        guard value.hasPrefix("+") else { return nil }
        let allowed = CharacterSet(charactersIn: "+0123456789 -().\u{00A0}")
        guard value.unicodeScalars.allSatisfy(allowed.contains),
              value.filter({ $0 == "+" }).count == 1
        else { return nil }
        let digits = value.filter { $0.isASCII && $0.isNumber }
        guard (7...15).contains(digits.count), digits.first != "0" else { return nil }
        return digits
    }
}

/// Links that open a conversation in its app.
enum MessageChatLinks {
    /// `whatsapp://send?phone=<digits>` opens the chat with that number.
    static func whatsAppChat(phoneDigits: String) -> URL? {
        guard (7...15).contains(phoneDigits.count),
              phoneDigits.allSatisfy({ $0.isASCII && $0.isNumber }),
              phoneDigits.first != "0"
        else { return nil }
        var components = URLComponents()
        components.scheme = "whatsapp"
        components.host = "send"
        components.queryItems = [URLQueryItem(name: "phone", value: phoneDigits)]
        return components.url
    }

    /// `imessage:<handle>` or `sms:<handle>` opens Messages on the
    /// conversation with that phone number or email address.
    static func messagesChat(handle: String, service: MessagesService) -> URL? {
        guard isValidHandle(handle) else { return nil }
        var components = URLComponents()
        components.scheme = service == .sms || service == .rcs ? "sms" : "imessage"
        components.path = handle
        return components.url
    }

    /// A phone number ("+15551234567") or an email address, nothing that
    /// could add a path or query to the link.
    static func isValidHandle(_ handle: String) -> Bool {
        guard !handle.isEmpty, handle.count <= 254 else { return false }
        if handle.contains("@") {
            let parts = handle.split(separator: "@", omittingEmptySubsequences: false)
            let forbidden = CharacterSet.whitespacesAndNewlines
                .union(CharacterSet(charactersIn: "/?#:;,&=%\\\"'<>"))
            return parts.count == 2
                && !parts[0].isEmpty
                && parts[1].contains(".")
                && !parts[1].hasPrefix(".") && !parts[1].hasSuffix(".")
                && handle.unicodeScalars.allSatisfy { !forbidden.contains($0) && $0.value > 0x20 }
        }
        let digits = handle.hasPrefix("+") ? handle.dropFirst() : Substring(handle)
        return (3...20).contains(digits.count) && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
