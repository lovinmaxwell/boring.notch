//
//  UnlockSound.swift
//  Notchyard
//
//  An optional sound played when the padlock in the notch opens on unlock: one of the
//  macOS system sounds or a short file the user picks (copied into the app's own folder).
//

import AppKit
import Defaults
import Foundation

/// Which sound plays.
enum UnlockSoundSource: Equatable {
    case system(String)
    case custom(String)

    /// The user's own file wins only when one was imported; otherwise the system sound plays.
    static func resolve(usesCustomFile: Bool, customFileName: String?, systemName: String) -> UnlockSoundSource {
        if usesCustomFile, let customFileName, !customFileName.isEmpty {
            return .custom(customFileName)
        }
        return .system(systemName)
    }
}

/// Checks a file before it becomes the unlock sound: a short audio clip of a known type.
enum UnlockSoundFileCheck {
    static let allowedExtensions: Set<String> = ["aiff", "aif", "aifc", "wav", "caf", "mp3", "m4a"]
    static let maximumBytes = 5_000_000
    static let maximumDuration: TimeInterval = 10

    enum Problem: Error, Equatable {
        case unsupportedType
        case tooLarge
        case unreadable
        case tooLong

        var message: String {
            switch self {
            case .unsupportedType:
                String(localized: "Choose an AIFF, WAV, CAF, MP3 or M4A file.")
            case .tooLarge:
                String(localized: "The file is larger than 5 MB.")
            case .unreadable:
                String(localized: "The file could not be played.")
            case .tooLong:
                String(localized: "Choose a sound of 10 seconds or less.")
            }
        }
    }

    /// `duration` is nil when the file could not be opened as audio.
    static func problem(fileExtension: String, byteCount: Int, duration: TimeInterval?) -> Problem? {
        guard allowedExtensions.contains(fileExtension.lowercased()) else { return .unsupportedType }
        guard byteCount <= maximumBytes else { return .tooLarge }
        guard let duration, duration > 0 else { return .unreadable }
        guard duration <= maximumDuration else { return .tooLong }
        return nil
    }
}

@MainActor
final class UnlockSoundPlayer {
    static let shared = UnlockSoundPlayer()

    /// Kept alive while it plays; a released NSSound stops.
    private var sound: NSSound?

    /// Used when the system folder cannot be listed.
    static let fallbackSystemSoundNames = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
        "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink",
    ]

    static let systemSoundsDirectory = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)

    /// The system sounds by name, sorted.
    static func systemSoundNames(in directory: URL = systemSoundsDirectory) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let names = Set(files
            .filter { UnlockSoundFileCheck.allowedExtensions.contains($0.pathExtension.lowercased()) }
            .map { $0.deletingPathExtension().lastPathComponent })
        return names.isEmpty ? fallbackSystemSoundNames : names.sorted()
    }

    /// The app's own folder for the imported file (inside its sandbox container).
    static var customSoundDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("boringNotch/UnlockSound", isDirectory: true)
    }

    private init() {}

    /// Called when the unlock morph starts.
    func playIfEnabled() {
        guard Defaults[.unlockSoundEnabled] else { return }
        play()
    }

    /// Plays the chosen sound now (also used by the Preview button).
    func play() {
        let source = UnlockSoundSource.resolve(
            usesCustomFile: Defaults[.unlockSoundUsesCustomFile],
            customFileName: Defaults[.unlockSoundCustomFileName],
            systemName: Defaults[.unlockSoundSystemName]
        )
        let next: NSSound?
        switch source {
        case .system(let name):
            next = NSSound(named: NSSound.Name(name))?.copy() as? NSSound
        case .custom(let fileName):
            next = NSSound(contentsOf: Self.customSoundDirectory.appendingPathComponent(fileName), byReference: false)
        }
        guard let next else { return }
        sound?.stop()
        next.volume = Float(min(max(Defaults[.unlockSoundVolume], 0), 1))
        sound = next
        next.play()
    }

    /// Copies a file the user picked into the app's folder and selects it.
    func importCustomFile(from url: URL) throws {
        let byteCount = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        let duration = NSSound(contentsOf: url, byReference: true)?.duration
        if let problem = UnlockSoundFileCheck.problem(
            fileExtension: url.pathExtension, byteCount: byteCount, duration: duration
        ) {
            throw problem
        }

        let directory = Self.customSoundDirectory
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = "unlock.\(url.pathExtension.lowercased())"
        let staged = directory.appendingPathComponent(".incoming-\(fileName)")
        try? fileManager.removeItem(at: staged)
        try fileManager.copyItem(at: url, to: staged)

        removeCustomFileFromDisk()
        try fileManager.moveItem(at: staged, to: directory.appendingPathComponent(fileName))
        Defaults[.unlockSoundCustomFileName] = fileName
        Defaults[.unlockSoundUsesCustomFile] = true
    }

    /// Deletes the imported file and goes back to the system sound.
    func removeCustomFile() {
        removeCustomFileFromDisk()
        Defaults[.unlockSoundCustomFileName] = nil
        Defaults[.unlockSoundUsesCustomFile] = false
    }

    private func removeCustomFileFromDisk() {
        guard let fileName = Defaults[.unlockSoundCustomFileName] else { return }
        try? FileManager.default.removeItem(at: Self.customSoundDirectory.appendingPathComponent(fileName))
    }
}
