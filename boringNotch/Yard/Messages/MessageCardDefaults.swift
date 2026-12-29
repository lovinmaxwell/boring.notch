//
//  MessageCardDefaults.swift
//  Notchyard
//
//  Settings for message cards: mirrored Messages and WhatsApp notifications
//  shown with the sender and quick actions. Everything is off by default.
//

import Defaults
import Foundation

extension Defaults.Keys {
    /// Show Messages notifications as message cards with Reply, Attach and
    /// Open chat. Reply and Attach ask macOS for permission to control
    /// Messages the first time they are used.
    static let messageCardsMessages = Key<Bool>("messageCardsMessages", default: false)
    /// Mirror WhatsApp Desktop's notifications as message cards with an
    /// Open chat button. Nothing is read from WhatsApp itself.
    static let messageCardsWhatsApp = Key<Bool>("messageCardsWhatsApp", default: false)
    /// Look senders up in Contacts for their photo (and, for WhatsApp, the
    /// phone number used to open the right chat).
    static let messageCardsContactPhotos = Key<Bool>("messageCardsContactPhotos", default: false)
}
