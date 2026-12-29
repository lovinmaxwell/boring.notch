//
//  MessageCardTests.swift
//  boringNotch
//
//  Which notifications become message cards, what the card reads from the
//  banner, the links that open a chat, and how a reply picks its
//  conversation in Messages.
//

import AppKit
import XCTest
@testable import boringNotch

final class MessageCardTests: XCTestCase {

    private func notification(
        bundleID: String?,
        appName: String? = nil,
        title: String?,
        subtitle: String? = nil,
        body: String? = nil
    ) -> SystemNotification {
        SystemNotification(
            id: UUID().uuidString,
            appName: appName,
            bundleID: bundleID,
            title: title,
            subtitle: subtitle,
            body: body,
            receivedAt: Date()
        )
    }

    // MARK: Routing

    func testSourceMatchesMessagesByBundleIDOnly() {
        XCTAssertEqual(MessageApp.source(bundleID: "com.apple.MobileSMS", appName: nil), .messages)
        XCTAssertEqual(MessageApp.source(bundleID: "com.apple.mobilesms", appName: "Nachrichten"), .messages)
        // The name is localized and could be any app called "Messages".
        XCTAssertNil(MessageApp.source(bundleID: nil, appName: "Messages"))
    }

    func testSourceMatchesBothWhatsAppApps() {
        XCTAssertEqual(MessageApp.source(bundleID: "net.whatsapp.WhatsApp", appName: nil), .whatsApp)
        XCTAssertEqual(MessageApp.source(bundleID: "desktop.WhatsApp", appName: nil), .whatsApp)
        XCTAssertEqual(MessageApp.source(bundleID: nil, appName: "\u{200E}WhatsApp "), .whatsApp)
    }

    func testOtherAppsAreNotMessageCards() {
        XCTAssertNil(MessageApp.source(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack"))
        // A known bundle ID wins over a look-alike name.
        XCTAssertNil(MessageApp.source(bundleID: "com.example.WhatsAppNotifier", appName: "WhatsApp"))
        XCTAssertNil(MessageApp.source(bundleID: nil, appName: nil))
    }

    func testCardNeedsItsAppSwitchedOn() {
        let banner = notification(bundleID: "com.apple.MobileSMS", title: "Alice", body: "Hi")
        XCTAssertNil(MessageCardContent.card(for: banner, enabledApps: []))
        XCTAssertNil(MessageCardContent.card(for: banner, enabledApps: [.whatsApp]))
        XCTAssertEqual(MessageCardContent.card(for: banner, enabledApps: [.messages])?.sender, "Alice")
    }

    func testBannerWithoutSenderStaysAPlainNotification() {
        // Previews hidden: macOS shows the app's name and no sender.
        let hidden = notification(bundleID: "com.apple.MobileSMS", title: "Messages", body: "Notification")
        XCTAssertNil(MessageCardContent.card(for: hidden, enabledApps: [.messages]))
        let empty = notification(bundleID: "net.whatsapp.WhatsApp", title: "  ", body: "Hi")
        XCTAssertNil(MessageCardContent.card(for: empty, enabledApps: [.whatsApp]))
    }

    func testMirroredBundleIDsFollowEnabledApps() {
        XCTAssertEqual(MessageApp.bundleIDs(enabled: []), [])
        XCTAssertEqual(MessageApp.bundleIDs(enabled: [.messages]), ["com.apple.MobileSMS"])
        XCTAssertEqual(
            MessageApp.bundleIDs(enabled: [.messages, .whatsApp]),
            ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "desktop.WhatsApp"]
        )
    }

    // MARK: Banner text

    func testMessagesCardKeepsConversationAndSubtitle() throws {
        let content = try XCTUnwrap(MessageCardContent(
            app: .messages, title: "Family", subtitle: "Alice", body: "Dinner at 7?"
        ))
        XCTAssertEqual(content.sender, "Family")
        XCTAssertEqual(content.conversation, "Family")
        XCTAssertEqual(content.subtitle, "Alice")
        XCTAssertEqual(content.text, "Dinner at 7?")
        XCTAssertNil(content.group)
    }

    func testWhatsAppGroupTitleSplitsSenderAndGroup() throws {
        let content = try XCTUnwrap(MessageCardContent(
            app: .whatsApp, title: "~ Bob @ Climbing Club", subtitle: nil, body: "See you there"
        ))
        XCTAssertEqual(content.sender, "Bob")
        XCTAssertEqual(content.group, "Climbing Club")
        XCTAssertEqual(content.conversation, "~ Bob @ Climbing Club")
    }

    func testWhatsAppUnsavedSenderLosesMarker() throws {
        let content = try XCTUnwrap(MessageCardContent(app: .whatsApp, title: "~Carol", subtitle: "", body: nil))
        XCTAssertEqual(content.sender, "Carol")
        XCTAssertNil(content.subtitle)
        XCTAssertNil(content.text)
    }

    func testWhatsAppNumberSenderGivesPhoneDigits() throws {
        let content = try XCTUnwrap(MessageCardContent(
            app: .whatsApp, title: "\u{202A}+44 20 7946 0958\u{202C}", subtitle: nil, body: "Hello"
        ))
        XCTAssertEqual(content.senderPhoneDigits, "442079460958")
    }

    func testGroupNeverGivesPhoneDigits() throws {
        let content = try XCTUnwrap(MessageCardContent(
            app: .whatsApp, title: "+1 555 123 4567 @ Team", subtitle: nil, body: nil
        ))
        XCTAssertNil(content.senderPhoneDigits)
    }

    func testInternationalPhoneDigits() {
        XCTAssertEqual(MessageCardText.internationalPhoneDigits("+1 (555) 123-4567"), "15551234567")
        XCTAssertEqual(MessageCardText.internationalPhoneDigits("+49\u{00A0}30\u{00A0}1234567"), "49301234567")
        // Without a country code the country would be a guess.
        XCTAssertNil(MessageCardText.internationalPhoneDigits("020 7946 0958"))
        XCTAssertNil(MessageCardText.internationalPhoneDigits("+12"))
        XCTAssertNil(MessageCardText.internationalPhoneDigits("+1 555 CALL NOW"))
        XCTAssertNil(MessageCardText.internationalPhoneDigits("++15551234567"))
        XCTAssertNil(MessageCardText.internationalPhoneDigits("+0 555 123 4567"))
        XCTAssertNil(MessageCardText.internationalPhoneDigits("+1234567890123456"))
    }

    // MARK: Links

    func testWhatsAppChatLink() {
        XCTAssertEqual(
            MessageChatLinks.whatsAppChat(phoneDigits: "15551234567")?.absoluteString,
            "whatsapp://send?phone=15551234567"
        )
        XCTAssertNil(MessageChatLinks.whatsAppChat(phoneDigits: "1555&text=hi"))
        XCTAssertNil(MessageChatLinks.whatsAppChat(phoneDigits: "123"))
        XCTAssertNil(MessageChatLinks.whatsAppChat(phoneDigits: "0155512345"))
    }

    func testMessagesChatLinkUsesTheChatsService() {
        XCTAssertEqual(
            MessageChatLinks.messagesChat(handle: "+15551234567", service: .iMessage)?.absoluteString,
            "imessage:+15551234567"
        )
        XCTAssertEqual(
            MessageChatLinks.messagesChat(handle: "+15551234567", service: .sms)?.absoluteString,
            "sms:+15551234567"
        )
        XCTAssertEqual(
            MessageChatLinks.messagesChat(handle: "alice@example.com", service: .any)?.absoluteString,
            "imessage:alice@example.com"
        )
    }

    func testMessagesChatLinkRefusesOddHandles() {
        for handle in ["", "a/b@example.com", "+1555?body=x", "alice@example", "alice@@example.com",
                       "alice @example.com", "+1 555 123", "javascript:alert(1)", "alice@.com"] {
            XCTAssertNil(MessageChatLinks.messagesChat(handle: handle, service: .iMessage), handle)
        }
    }

    // MARK: Picking the conversation

    func testServiceFromChatID() {
        XCTAssertEqual(MessagesService(chatID: "iMessage;-;+15551234567"), .iMessage)
        XCTAssertEqual(MessagesService(chatID: "SMS;-;+15551234567"), .sms)
        XCTAssertEqual(MessagesService(chatID: "RCS;-;+15551234567"), .rcs)
        XCTAssertEqual(MessagesService(chatID: "any;-;+15551234567"), .any)
        XCTAssertEqual(MessagesService(chatID: ""), .unknown)
    }

    func testTargetPrefersIMessageForOnePerson() {
        let sms = MessagesChat(id: "SMS;-;+15551234567", handles: ["+15551234567"])
        let iMessage = MessagesChat(id: "iMessage;-;+15551234567", handles: ["+15551234567"])
        XCTAssertEqual(MessagesChat.target(among: [sms, iMessage]), iMessage)
        XCTAssertEqual(MessagesChat.target(among: [sms]), sms)
    }

    func testTargetRefusesTwoDifferentPeopleWithOneName() {
        let first = MessagesChat(id: "iMessage;-;+15551234567", handles: ["+15551234567"])
        let second = MessagesChat(id: "iMessage;-;+15557654321", handles: ["+15557654321"])
        XCTAssertNil(MessagesChat.target(among: [first, second]))
        XCTAssertNil(MessagesChat.target(among: []))
    }

    func testTargetKeepsAGroupWithTheSamePeople() {
        let group = MessagesChat(id: "iMessage;+;chat1234", handles: ["+15551234567", "bob@example.com"])
        let sameGroup = MessagesChat(id: "any;+;chat1234", handles: ["BOB@example.com", "+15551234567"])
        XCTAssertEqual(MessagesChat.target(among: [sameGroup, group]), group)
        XCTAssertTrue(group.isGroup)
        XCTAssertNil(group.openURL)
    }

    func testTargetFromPeopleWithoutAChat() {
        let person = MessagesChat(id: "", handles: ["+15551234567"])
        XCTAssertEqual(MessagesChat.target(among: [person, person]), person)
        // One contact reachable at a number and an address: not sure which.
        XCTAssertNil(MessagesChat.target(among: [person, MessagesChat(id: "", handles: ["a@example.com"])]))
        XCTAssertEqual(person.openURL?.absoluteString, "imessage:+15551234567")
    }

    func testTargetSkipsChatsWithUnusableHandles() {
        let broken = MessagesChat(id: "iMessage;-;x", handles: ["not a handle"])
        let good = MessagesChat(id: "iMessage;-;+15551234567", handles: ["+15551234567"])
        XCTAssertEqual(MessagesChat.target(among: [broken, good]), good)
        XCTAssertNil(MessagesChat.target(among: [MessagesChat(id: "iMessage;-;y", handles: [])]))
    }

    func testParsesFindChatsResult() {
        func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
            let descriptor = NSAppleEventDescriptor.list()
            for (index, item) in items.enumerated() { descriptor.insert(item, at: index + 1) }
            return descriptor
        }
        let result = list([
            list([NSAppleEventDescriptor(string: "iMessage;+;chat1"),
                  list([NSAppleEventDescriptor(string: "+15551234567"), NSAppleEventDescriptor(string: "b@example.com")])]),
            list([NSAppleEventDescriptor(string: ""), list([NSAppleEventDescriptor(string: "+15557654321")])]),
            NSAppleEventDescriptor(string: "unexpected")
        ])
        XCTAssertEqual(MessagesChat.parse(result), [
            MessagesChat(id: "iMessage;+;chat1", handles: ["+15551234567", "b@example.com"]),
            MessagesChat(id: "", handles: ["+15557654321"])
        ])
        XCTAssertEqual(MessagesChat.parse(NSAppleEventDescriptor.list()), [])
    }

    // MARK: Scripting

    func testHandlerEventCarriesArgumentsAsParameters() throws {
        let text = "Hi \"there\" \u{00AC} end tell"
        let event = MessagesScripting.subroutineEvent("sendToChat", [
            NSAppleEventDescriptor(string: "iMessage;-;+15551234567"),
            NSAppleEventDescriptor(string: text)
        ])
        XCTAssertEqual(event.eventClass, 0x6173_6372) // 'ascr'
        XCTAssertEqual(event.eventID, 0x7073_6272) // 'psbr'
        XCTAssertEqual(event.paramDescriptor(forKeyword: 0x736E_616D)?.stringValue, "sendtochat") // 'snam'
        let arguments = try XCTUnwrap(event.paramDescriptor(forKeyword: keyDirectObject))
        XCTAssertEqual(arguments.numberOfItems, 2)
        XCTAssertEqual(arguments.atIndex(2)?.stringValue, text)
    }

    func testScriptErrorsMapToWhatTheUserCanDo() {
        XCTAssertEqual(MessagesScripting.mapError(number: -1743, message: nil), .notAuthorized)
        XCTAssertEqual(MessagesScripting.mapError(number: -1728, message: nil), .conversationNotFound)
        XCTAssertEqual(MessagesScripting.mapError(number: -1712, message: nil), .timedOut)
        XCTAssertEqual(MessagesScripting.mapError(number: -50, message: "Bad"), .failed("Bad"))
    }
}
