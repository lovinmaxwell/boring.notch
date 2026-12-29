//
//  ColourHistory.swift
//  Notchyard
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  "Your colours": every colour from the screen colour picker and the colour reader, kept in
//  the app's own storage across launches, with an optional name, delete and export.
//

import Foundation

struct ColourHistoryEntry: Codable, Identifiable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        /// Sampled from the screen with the colour picker.
        case screen
        /// Read from something held to the screen.
        case object
    }

    let id: UUID
    var date: Date
    var red: Double
    var green: Double
    var blue: Double
    var name: String?
    var source: Source
    /// For object readings: whether this Mac's white was calibrated when it was read.
    var calibrated: Bool?

    init(id: UUID = UUID(), date: Date = Date(), colour: SampledColor, source: Source, calibrated: Bool? = nil, name: String? = nil) {
        self.id = id
        self.date = date
        red = colour.red
        green = colour.green
        blue = colour.blue
        self.source = source
        self.calibrated = calibrated
        self.name = name
    }

    var colour: SampledColor { SampledColor(red: red, green: green, blue: blue, alpha: 1) }
}

@MainActor
final class ColourHistoryStore: ObservableObject {
    static let shared = ColourHistoryStore(fileURL: ColourHistoryStore.defaultFileURL)
    /// The oldest colours go once there are more than this.
    static let limit = 500

    /// Newest first.
    @Published private(set) var entries: [ColourHistoryEntry] = []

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
        return dir.appendingPathComponent("your-colours.json")
    }

    @discardableResult
    func add(_ colour: SampledColor, source: ColourHistoryEntry.Source, calibrated: Bool? = nil) -> ColourHistoryEntry {
        let entry = ColourHistoryEntry(colour: colour, source: source, calibrated: calibrated)
        entries.insert(entry, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        saveNow()
        return entry
    }

    /// Sets or clears (empty text) a colour's name; saves shortly after the last change.
    func rename(_ id: UUID, to name: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = trimmed.isEmpty ? nil : trimmed
        guard entries[index].name != newName else { return }
        entries[index].name = newName
        scheduleSave()
    }

    func delete(_ id: UUID) {
        entries.removeAll { $0.id == id }
        saveNow()
    }

    func deleteAll() {
        entries.removeAll()
        saveNow()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([ColourHistoryEntry].self, from: data) else { return }
        entries = saved.sorted { $0.date > $1.date }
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
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}

// MARK: - Export

enum ColourHistoryExport {
    /// One row per colour, oldest first, with a header row.
    static func csv(_ entries: [ColourHistoryEntry]) -> String {
        let formatter = ISO8601DateFormatter()
        var lines = ["date,name,hex,rgb,oklch,source,calibrated"]
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            let colour = entry.colour
            let fields = [
                formatter.string(from: entry.date),
                entry.name ?? "",
                colour.hex,
                colour.rgb,
                colour.oklch,
                entry.source.rawValue,
                entry.calibrated.map { $0 ? "yes" : "no" } ?? ""
            ]
            lines.append(fields.map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The same colours as JSON, with every colour format spelled out.
    static func json(_ entries: [ColourHistoryEntry]) throws -> Data {
        struct Row: Encodable {
            let date: Date
            let name: String?
            let hex: String
            let rgb: String
            let oklch: String
            let source: String
            let calibrated: Bool?
        }
        let rows = entries.sorted(by: { $0.date < $1.date }).map { entry in
            Row(date: entry.date, name: entry.name, hex: entry.colour.hex, rgb: entry.colour.rgb,
                oklch: entry.colour.oklch, source: entry.source.rawValue, calibrated: entry.calibrated)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(rows)
    }

    /// Quotes a CSV field when it holds a comma, a quote or a line break, and defuses text a
    /// spreadsheet would run as a formula.
    private static func field(_ value: String) -> String {
        var text = value
        if let first = text.first, "=+-@".contains(first) { text = "'" + text }
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
