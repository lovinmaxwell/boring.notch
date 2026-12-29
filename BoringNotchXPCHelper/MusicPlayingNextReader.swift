//
//  MusicPlayingNextReader.swift
//  BoringNotchXPCHelper
//
//  Reads the song titles and artists in the Music app's "Playing Next" panel through
//  Accessibility. Only the Music app is read, only that panel, and only titles and artists are
//  sent back.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import ApplicationServices

extension BoringNotchXPCHelper {
    @objc func readMusicPlayingNext(with reply: @escaping (Data) -> Void) {
        let reading = MusicPlayingNextAX.read()
        reply((try? JSONEncoder().encode(reading)) ?? Data())
    }

    @objc func showMusicPlayingNext(with reply: @escaping (Bool) -> Void) {
        reply(MusicPlayingNextAX.showPanel())
    }
}

private enum MusicPlayingNextAX {
    private static let maximumSearchDepth = 8
    private static let maximumSnapshotDepth = 12
    private static let maximumSnapshotNodes = 800

    static func read() -> MusicPlayingNextReading {
        guard AXIsProcessTrusted() else { return MusicPlayingNextReading(status: .noAccessibility) }
        guard let app = musicApplication() else { return MusicPlayingNextReading(status: .notRunning) }
        let windows = elements(app, kAXWindowsAttribute)
        guard !windows.isEmpty else { return MusicPlayingNextReading(status: .noWindow) }
        for window in windows {
            if let container = findContainer(in: window, depth: 0) {
                var budget = maximumSnapshotNodes
                let snapshot = snapshot(container, depth: 0, budget: &budget)
                return MusicPlayingNextParser.reading(fromQueueContainer: snapshot)
            }
        }
        return MusicPlayingNextParser.reading(fromQueueContainer: nil)
    }

    /// Presses the mini player's panel button, or the View menu item with the panel's shortcut.
    static func showPanel() -> Bool {
        guard AXIsProcessTrusted(), let app = musicApplication() else { return false }
        for window in elements(app, kAXWindowsAttribute) {
            if findContainer(in: window, depth: 0) != nil { return true }
            if let button = findElement(withIdentifier: MusicPlayingNextParser.panelButtonIdentifier, in: window, depth: 0) {
                return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
            }
        }
        guard let menuBar = element(app, kAXMenuBarAttribute) else { return false }
        for menuBarItem in elements(menuBar, kAXChildrenAttribute) {
            for menu in elements(menuBarItem, kAXChildrenAttribute) {
                for item in elements(menu, kAXChildrenAttribute)
                where string(item, kAXMenuItemCmdCharAttribute) == MusicPlayingNextParser.panelMenuShortcutCharacter
                    && (number(item, kAXMenuItemCmdModifiersAttribute) == MusicPlayingNextParser.panelMenuShortcutModifiers) {
                    return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                }
            }
        }
        return false
    }

    private static func musicApplication() -> AXUIElement? {
        guard let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: MusicPlayingNextParser.musicBundleIdentifier
        ).first(where: { !$0.isTerminated }) else { return nil }
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1.0)
        return app
    }

    private static func findContainer(in element: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth <= maximumSearchDepth, let role = string(element, kAXRoleAttribute) else { return nil }
        let children = elements(element, kAXChildrenAttribute)
        let signatures = children.map { child in
            (role: string(child, kAXRoleAttribute) ?? "", identifier: string(child, kAXIdentifierAttribute))
        }
        if MusicPlayingNextParser.isQueueContainer(
            role: role,
            identifier: string(element, kAXIdentifierAttribute),
            childSignatures: signatures
        ) {
            return element
        }
        guard MusicPlayingNextParser.shouldSearchInside(role: role) else { return nil }
        for child in children {
            if let found = findContainer(in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func findElement(withIdentifier identifier: String, in element: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth <= maximumSearchDepth else { return nil }
        if string(element, kAXIdentifierAttribute) == identifier { return element }
        guard let role = string(element, kAXRoleAttribute), MusicPlayingNextParser.shouldSearchInside(role: role) else {
            return nil
        }
        for child in elements(element, kAXChildrenAttribute) {
            if let found = findElement(withIdentifier: identifier, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func snapshot(_ element: AXUIElement, depth: Int, budget: inout Int) -> AXNodeSnapshot {
        budget -= 1
        let role = string(element, kAXRoleAttribute) ?? ""
        var node = AXNodeSnapshot(role: role, identifier: string(element, kAXIdentifierAttribute))
        if role == "AXStaticText" || role == "AXTextField" {
            node.text = string(element, kAXValueAttribute) ?? string(element, kAXDescriptionAttribute)
        } else if role == "AXCheckBox" {
            node.isOn = number(element, kAXValueAttribute).map { $0 != 0 }
        }
        guard depth < maximumSnapshotDepth else { return node }
        for child in elements(element, kAXChildrenAttribute) {
            guard budget > 0 else { break }
            node.children.append(snapshot(child, depth: depth + 1, budget: &budget))
        }
        return node
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func number(_ element: AXUIElement, _ attribute: String) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.intValue
    }
}
