//
//  CueReaderStore.swift
//  Notchyard
//
//  The Cue Reader's script library (kept in the app's own storage) and its settings.
//

import AppKit
import Combine
import Defaults
import Foundation
import UniformTypeIdentifiers

struct CueScript: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var text: String
    var modifiedAt: Date

    init(id: UUID = UUID(), title: String, text: String, modifiedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.text = text
        self.modifiedAt = modifiedAt
    }

    var wordCount: Int { SpeechFollower.words(in: text).count }

    /// Reading time at `wordsPerMinute`, rounded up to whole minutes.
    func minutes(atWordsPerMinute wordsPerMinute: Double) -> Int {
        guard wordsPerMinute > 0 else { return 0 }
        return Int((Double(wordCount) / wordsPerMinute).rounded(.up))
    }
}

@MainActor
final class CueScriptStore: ObservableObject {
    static let shared = CueScriptStore(fileURL: CueScriptStore.defaultFileURL)

    @Published private(set) var scripts: [CueScript] = []
    private let fileURL: URL
    private var saveTask: Task<Void, Never>?

    init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL), let saved = try? JSONDecoder().decode([CueScript].self, from: data) {
            scripts = saved
        }
    }

    static var defaultFileURL: URL {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let dir = support.appendingPathComponent("boringNotch", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cue-scripts.json")
    }

    func script(_ id: UUID) -> CueScript? { scripts.first { $0.id == id } }

    @discardableResult
    func create(title: String = String(localized: "Untitled script"), text: String = "") -> CueScript {
        let script = CueScript(title: title, text: text)
        scripts.insert(script, at: 0)
        save()
        return script
    }

    func update(_ id: UUID, title: String? = nil, text: String? = nil) {
        guard let index = scripts.firstIndex(where: { $0.id == id }) else { return }
        if let title { scripts[index].title = title }
        if let text { scripts[index].text = text }
        scripts[index].modifiedAt = Date()
        scheduleSave()
    }

    func delete(_ id: UUID) {
        scripts.removeAll { $0.id == id }
        save()
    }

    /// Asks for text, RTF or Word files and adds each as a script. Returns the first new id.
    func importFiles() -> UUID? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .rtf, .rtfd, UTType("org.openxmlformats.wordprocessingml.document")].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.message = String(localized: "Choose text files to add to the script library.")
        guard panel.runModal() == .OK else { return nil }
        var first: UUID?
        for url in panel.urls {
            guard let text = Self.readText(from: url) else { continue }
            let script = create(title: url.deletingPathExtension().lastPathComponent, text: text)
            first = first ?? script.id
        }
        return first
    }

    private static func readText(from url: URL) -> String? {
        if let attributed = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            return attributed.string
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func save() {
        saveTask?.cancel()
        saveTask = nil
        guard let data = try? JSONEncoder().encode(scripts) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}

extension Defaults.Keys {
    /// The Cue Reader (script library and reading panel under the notch). Off by default.
    static let cueReaderEnabled = Key<Bool>("cueReaderEnabled", default: false)
    /// Paced scrolling speed in words per minute.
    static let cueReaderWordsPerMinute = Key<Double>("cueReaderWordsPerMinute", default: 140)
    static let cueReaderFontSize = Key<Double>("cueReaderFontSize", default: 22)
    /// Mirror the text horizontally (for a beam-splitter glass).
    static let cueReaderMirrored = Key<Bool>("cueReaderMirrored", default: false)
    /// Follow the voice with on-device speech recognition instead of a fixed pace. Off by default.
    static let cueReaderVoiceFollow = Key<Bool>("cueReaderVoiceFollow", default: false)
    static let cueReaderPanelWidth = Key<Double>("cueReaderPanelWidth", default: 480)
    static let cueReaderPanelHeight = Key<Double>("cueReaderPanelHeight", default: 170)
}
