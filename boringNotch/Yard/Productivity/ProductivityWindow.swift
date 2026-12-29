//
//  ProductivityWindow.swift
//  Notchyard
//
//  A regular titled window that hosts one SwiftUI view (the to-dos, notes, scripts and
//  reader library windows). One window per identifier; showing it again brings it forward.
//

import AppKit
import SwiftUI

@MainActor
final class ProductivityWindow: NSObject, NSWindowDelegate {
    private static var open: [String: ProductivityWindow] = [:]

    private let window: NSWindow
    private let identifier: String

    /// Shows the window named `identifier`, creating it with `content` the first time.
    static func show<Content: View>(
        identifier: String,
        title: String,
        size: CGSize,
        minSize: CGSize? = nil,
        content: () -> Content
    ) {
        if let existing = open[identifier] {
            existing.bringForward()
            return
        }
        let controller = ProductivityWindow(identifier: identifier, title: title, size: size, minSize: minSize, content: AnyView(content()))
        open[identifier] = controller
        controller.window.center()
        controller.bringForward()
    }

    static func close(identifier: String) {
        open[identifier]?.window.close()
    }

    static func isOpen(_ identifier: String) -> Bool { open[identifier] != nil }

    private init(identifier: String, title: String, size: CGSize, minSize: CGSize?, content: AnyView) {
        self.identifier = identifier
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = title
        window.identifier = NSUserInterfaceItemIdentifier("Notchyard.\(identifier)")
        window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenNone]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        if let minSize { window.contentMinSize = minSize }
        window.contentView = NSHostingView(rootView: content)
        window.delegate = self
    }

    private func bringForward() {
        NSApp.applyDockIconPreference()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        Self.open[identifier] = nil
        window.contentView = nil
        DispatchQueue.main.async { NSApp.applyDockIconPreference() }
    }
}
