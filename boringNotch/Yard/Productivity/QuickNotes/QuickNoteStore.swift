//
//  QuickNoteStore.swift
//  Notchyard
//
//  Quick notes kept in the app's own storage (Application Support), separate from the
//  Apple Notes tab. Each note is rich text saved as RTF.
//

import AppKit
import Combine
import Defaults
import Foundation

struct QuickNote: Codable, Identifiable, Equatable {
    let id: UUID
    var createdAt: Date
    var modifiedAt: Date
    /// The note as RTF (bold, italic, lists and checkbox characters).
    var rtf: Data
    /// Plain text copy for the list, the search and the notch preview.
    var plainText: String

    init(id: UUID = UUID(), date: Date = Date(), attributed: NSAttributedString = NSAttributedString()) {
        self.id = id
        createdAt = date
        modifiedAt = date
        rtf = QuickNoteText.rtfData(from: attributed)
        plainText = attributed.string
    }

    /// The first non-empty line, without list markers and checkboxes.
    var title: String {
        QuickNoteText.title(of: plainText) ?? String(localized: "New note", comment: "Title of an empty quick note")
    }

    /// The text after the title line, on one line.
    var snippet: String { QuickNoteText.snippet(of: plainText) }

    var attributed: NSAttributedString { QuickNoteText.attributed(fromRTF: rtf) }
}

@MainActor
final class QuickNoteStore: ObservableObject {
    static let shared = QuickNoteStore(fileURL: QuickNoteStore.defaultFileURL)

    /// Most recently changed first.
    @Published private(set) var notes: [QuickNote] = []

    private let fileURL: URL
    private var saveTask: Task<Void, Never>?

    init(fileURL: URL) {
        self.fileURL = fileURL
        load()
    }

    static var defaultFileURL: URL {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let dir = support.appendingPathComponent("boringNotch", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("quick-notes.json")
    }

    func note(_ id: UUID) -> QuickNote? { notes.first { $0.id == id } }

    @discardableResult
    func create(text: String = "") -> QuickNote {
        let note = QuickNote(attributed: QuickNoteText.attributed(plain: text))
        notes.insert(note, at: 0)
        saveNow()
        return note
    }

    /// Replaces a note's text; saves shortly after the last change.
    func update(_ id: UUID, attributed: NSAttributedString) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var note = notes[index]
        note.rtf = QuickNoteText.rtfData(from: attributed)
        guard note.plainText != attributed.string || note.rtf != notes[index].rtf else { return }
        note.plainText = attributed.string
        note.modifiedAt = Date()
        notes.remove(at: index)
        notes.insert(note, at: 0)
        scheduleSave()
    }

    /// Ticks or unticks the checkbox at UTF-16 offset `index` of a note's text.
    func toggleCheckbox(_ id: UUID, at index: Int) {
        guard let note = note(id) else { return }
        let text = NSMutableAttributedString(attributedString: note.attributed)
        guard QuickNoteText.toggleCheckbox(at: index, in: text) else { return }
        update(id, attributed: text)
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        saveNow()
    }

    /// Notes whose text contains `query` (case and accent insensitive); all notes for an empty query.
    func search(_ query: String) -> [QuickNote] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return notes }
        return notes.filter { $0.plainText.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([QuickNote].self, from: data) else { return }
        notes = saved.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let data = try? JSONEncoder().encode(notes) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}

extension Defaults.Keys {
    /// The Quick Notes workspace and editor window. Off by default.
    static let quickNotesEnabled = Key<Bool>("quickNotesEnabled", default: false)
}
