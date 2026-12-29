//
//  TimerSound.swift
//  Notchyard
//
//  The sound a timer plays when it ends: one of the sounds that ship with macOS, the
//  user's own file (kept through a security-scoped bookmark), or nothing.
//

import AppKit
import Defaults
import UniformTypeIdentifiers

@MainActor
enum TimerSound {
    /// Sounds in /System/Library/Sounds, played by name through NSSound.
    static let systemSounds = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
        "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink",
    ]

    private static var current: NSSound?

    static func playChosen() {
        play(Defaults[.timersSound])
    }

    /// Plays a choice in the `timersSound` format ("" = none, "system:<name>", "file").
    static func play(_ choice: String) {
        current?.stop()
        current = sound(for: choice)
        current?.play()
    }

    private static func sound(for choice: String) -> NSSound? {
        if choice.hasPrefix("system:") {
            let name = String(choice.dropFirst("system:".count))
            guard systemSounds.contains(name) else { return nil }
            return NSSound(named: NSSound.Name(name))
        }
        guard choice == "file", let url = resolvedFileURL() else { return nil }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        // NSSound reads the whole file here, so access can end afterwards.
        guard let data = try? Data(contentsOf: url) else { return nil }
        return NSSound(data: data)
    }

    static func resolvedFileURL() -> URL? {
        guard let bookmark = Defaults[.timersSoundFileBookmark] else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            Defaults[.timersSoundFileBookmark] = fresh
        }
        return url
    }

    /// Asks for an audio file and makes it the timer sound.
    static func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose a sound to play when a timer ends.")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let bookmark = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
        else { return }
        Defaults[.timersSoundFileBookmark] = bookmark
        Defaults[.timersSound] = "file"
    }
}
