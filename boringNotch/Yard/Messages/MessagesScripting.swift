//
//  MessagesScripting.swift
//  Notchyard
//
//  Finds a conversation in Messages and sends a reply to it with Apple
//  Events (Messages' own scripting dictionary). Used only while message
//  cards for Messages are switched on, and only when the user presses
//  Reply, Attach or Open chat on a card.
//
//  Apple Events rather than the banner's own Reply button: the banner is
//  moved off screen while it is mirrored and disappears after a few
//  seconds, its inline reply field lives in Notification Center's window,
//  and it cannot attach files. Messages' dictionary works for as long as
//  the card is shown and needs only one Automation consent.
//

import AppKit
import Foundation
import os

enum MessagesService: Equatable, Sendable {
    case iMessage
    case sms
    case rcs
    case any
    case unknown

    /// Messages' chat IDs start with the service: "iMessage;-;+15551234567",
    /// "SMS;-;…", "RCS;-;…", or "any;-;…" for a chat that picks one itself.
    init(chatID: String) {
        let prefix = chatID.split(separator: ";", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        switch prefix {
        case "imessage": self = .iMessage
        case "sms": self = .sms
        case "rcs": self = .rcs
        case "any": self = .any
        default: self = .unknown
        }
    }

    /// Lower is preferred when one person has several chats.
    fileprivate var rank: Int {
        switch self {
        case .iMessage: 0
        case .any: 1
        case .rcs: 2
        case .sms: 3
        case .unknown: 4
        }
    }
}

/// A Messages conversation as its scripting dictionary describes it.
/// `id` is empty for a person found without an existing chat.
struct MessagesChat: Equatable, Sendable {
    let id: String
    let handles: [String]

    var service: MessagesService { MessagesService(chatID: id) }
    var isGroup: Bool { handles.count > 1 }

    /// The conversation a reply goes to, or nil when the matches do not all
    /// belong to the same people: a reply must never reach the wrong person,
    /// so an ambiguous name sends nothing.
    static func target(among chats: [MessagesChat]) -> MessagesChat? {
        let chats = chats.filter { chat in
            !chat.handles.isEmpty && chat.handles.allSatisfy(MessageChatLinks.isValidHandle)
        }
        guard let first = chats.first else { return nil }
        let people = Set(first.handles.map(normalizedHandle))
        guard chats.allSatisfy({ Set($0.handles.map(normalizedHandle)) == people }) else { return nil }
        // Several people found without a chat cannot be told apart either.
        if chats.allSatisfy({ $0.id.isEmpty }) {
            return Set(chats.flatMap(\.handles)).count == 1 ? first : nil
        }
        return chats.filter { !$0.id.isEmpty }.min { $0.service.rank < $1.service.rank }
    }

    /// The link that opens this conversation, for a chat with one person.
    var openURL: URL? {
        guard handles.count == 1, let handle = handles.first else { return nil }
        return MessageChatLinks.messagesChat(handle: handle, service: service)
    }

    private static func normalizedHandle(_ handle: String) -> String {
        handle.lowercased()
    }

    /// Reads `findchats`' result: a list of {chat id, {handles}}.
    static func parse(_ descriptor: NSAppleEventDescriptor) -> [MessagesChat] {
        guard descriptor.numberOfItems > 0 else { return [] }
        var chats: [MessagesChat] = []
        for index in 1...descriptor.numberOfItems {
            guard let item = descriptor.atIndex(index), item.numberOfItems == 2,
                  let id = item.atIndex(1)?.stringValue,
                  let handleList = item.atIndex(2)
            else { continue }
            var handles: [String] = []
            if handleList.numberOfItems > 0 {
                for handleIndex in 1...handleList.numberOfItems {
                    if let handle = handleList.atIndex(handleIndex)?.stringValue, !handle.isEmpty {
                        handles.append(handle)
                    }
                }
            }
            chats.append(MessagesChat(id: id, handles: handles))
        }
        return chats
    }
}

enum MessagesScriptingError: LocalizedError, Equatable {
    case notAuthorized
    case conversationNotFound
    case timedOut
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            "Allow Messages for Notchyard in Privacy & Security › Automation."
        case .conversationNotFound:
            "Couldn't tell which conversation this is. Open it in Messages instead."
        case .timedOut:
            "Messages didn't respond."
        case .failed(let message):
            message
        }
    }
}

enum MessagesScripting {
    /// Handlers are called with their arguments as Apple Event parameters,
    /// so names and message text never become script source.
    static let source = """
    on findchats(conversationNames)
        set found to {}
        tell application id "com.apple.MobileSMS"
            repeat with conversationName in conversationNames
                set conversationName to conversationName as text
                try
                    set matchingChats to (every chat whose name is conversationName)
                on error
                    set matchingChats to {}
                end try
                repeat with matchingChat in matchingChats
                    set handleList to {}
                    try
                        set handleList to handle of every participant of matchingChat
                    end try
                    set end of found to {id of matchingChat, handleList}
                end repeat
                if (count of found) > 0 then return found
            end repeat
            repeat with conversationName in conversationNames
                set conversationName to conversationName as text
                try
                    set matchingPeople to (every participant whose full name is conversationName or handle is conversationName)
                on error
                    set matchingPeople to {}
                end try
                repeat with matchingPerson in matchingPeople
                    set end of found to {"", {handle of matchingPerson}}
                end repeat
                if (count of found) > 0 then return found
            end repeat
        end tell
        return found
    end findchats

    on sendtochat(chatID, messageText)
        tell application id "com.apple.MobileSMS"
            send messageText to chat id chatID
        end tell
        return true
    end sendtochat

    on sendtohandle(theHandle, messageText)
        tell application id "com.apple.MobileSMS"
            set targetPerson to missing value
            try
                tell (first account whose service type is iMessage)
                    set targetPerson to first participant whose handle is theHandle
                end tell
            end try
            if targetPerson is missing value then
                set targetPerson to first participant whose handle is theHandle
            end if
            send messageText to targetPerson
        end tell
        return true
    end sendtohandle
    """

    static let maximumReplyLength = 4_000

    /// The conversations named `names` (the banner's title, then subtitle).
    static func findChats(named names: [String]) async throws -> [MessagesChat] {
        let names = names.filter { !$0.isEmpty && $0.count <= 256 }
        guard !names.isEmpty else { return [] }
        let list = NSAppleEventDescriptor.list()
        for (index, name) in names.enumerated() {
            list.insert(NSAppleEventDescriptor(string: name), at: index + 1)
        }
        // The first call waits for the user to answer the consent prompt.
        let result = try await call("findchats", [list], timeout: 90)
        return MessagesChat.parse(result)
    }

    static func send(_ text: String, to chat: MessagesChat) async throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= maximumReplyLength else {
            throw MessagesScriptingError.failed("The reply is empty or too long.")
        }
        guard chat.handles.allSatisfy(MessageChatLinks.isValidHandle) else {
            throw MessagesScriptingError.conversationNotFound
        }
        let message = NSAppleEventDescriptor(string: text)
        if !chat.id.isEmpty {
            do {
                _ = try await call("sendtochat", [NSAppleEventDescriptor(string: chat.id), message], timeout: 20)
                return
            } catch MessagesScriptingError.notAuthorized {
                throw MessagesScriptingError.notAuthorized
            } catch {
                // Some chat IDs cannot be sent to directly; a chat with one
                // person can still be reached through that person.
                guard chat.handles.count == 1 else { throw error }
            }
        }
        guard chat.handles.count == 1, let handle = chat.handles.first else {
            throw MessagesScriptingError.conversationNotFound
        }
        _ = try await call("sendtohandle", [NSAppleEventDescriptor(string: handle), message], timeout: 20)
    }

    // MARK: - Running handlers

    private static let queue = DispatchQueue(label: "app.notchyard.messages-scripting")

    private static func call(
        _ handler: String,
        _ arguments: [NSAppleEventDescriptor],
        timeout: TimeInterval
    ) async throws -> NSAppleEventDescriptor {
        let event = EventBox(value: subroutineEvent(handler, arguments))
        // A hung Messages never answers; whichever side finishes first resumes.
        let resumed = OSAllocatedUnfairLock(initialState: false)
        let claim: @Sendable () -> Bool = {
            resumed.withLock { done in
                if done { return false }
                done = true
                return true
            }
        }
        let result: EventBox = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let outcome = run(event.value).map(EventBox.init(value:))
                guard claim() else { return }
                continuation.resume(with: outcome)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard claim() else { return }
                continuation.resume(throwing: MessagesScriptingError.timedOut)
            }
        }
        return result.value
    }

    /// Apple Event descriptors are immutable once built and only handed
    /// from one queue to the next.
    private struct EventBox: @unchecked Sendable {
        let value: NSAppleEventDescriptor
    }

    private static func run(_ event: NSAppleEventDescriptor) -> Result<NSAppleEventDescriptor, Error> {
        guard let script = NSAppleScript(source: source) else {
            return .failure(MessagesScriptingError.failed("Couldn't prepare the Messages script."))
        }
        var error: NSDictionary?
        let result = script.executeAppleEvent(event, error: &error)
        if error == nil {
            return .success(result)
        }
        let number = (error?[NSAppleScript.errorNumber] as? Int) ?? 0
        return .failure(mapError(number: number, message: error?[NSAppleScript.errorMessage] as? String))
    }

    static func mapError(number: Int, message: String?) -> MessagesScriptingError {
        switch number {
        case -1743, -10004: .notAuthorized
        case -1728, -1719, -1700: .conversationNotFound
        case -1712: .timedOut
        default: .failed(message ?? "Messages couldn't send the reply.")
        }
    }

    /// An AppleScript "call handler" event: class 'ascr', id 'psbr', the
    /// handler name under 'snam' and the arguments as the direct object.
    static func subroutineEvent(_ handler: String, _ arguments: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: fourCharCode("ascr"),
            eventID: fourCharCode("psbr"),
            targetDescriptor: .currentProcess(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(NSAppleEventDescriptor(string: handler.lowercased()), forKeyword: fourCharCode("snam"))
        let list = NSAppleEventDescriptor.list()
        for (index, argument) in arguments.enumerated() {
            list.insert(argument, at: index + 1)
        }
        event.setParam(list, forKeyword: keyDirectObject)
        return event
    }

    private static func fourCharCode(_ code: String) -> FourCharCode {
        code.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
