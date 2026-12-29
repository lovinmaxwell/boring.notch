//
//  ShortcutsXPCProtocol.swift
//  Notchyard
//
//  Listing and running the user's Shortcuts through the helper: the sandboxed app cannot list
//  them. The app only calls these while the Shortcuts workspace is switched on.
//

import Foundation

@objc protocol BoringNotchXPCHelperShortcutsProtocol {
    /// Replies the user's shortcuts as JSON-encoded `[ShortcutEntry]`, or empty data when
    /// they could not be listed.
    func listShortcuts(with reply: @escaping (Data) -> Void)
    /// Runs the shortcut with this identifier, which must be one `shortcuts list` reports,
    /// with optional text input. Replies whether it ran and its text output or error.
    func runShortcut(_ identifier: String, input: String?, with reply: @escaping (Bool, String) -> Void)
}

struct ShortcutEntry: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
}

enum ShortcutsCommand {
    static let executable = URL(fileURLWithPath: "/usr/bin/shortcuts")
    /// Longest text input accepted (characters).
    static let maximumInputLength = 100_000
    /// Longest output handed back to the app (characters).
    static let maximumOutputLength = 2_000

    /// Parses `shortcuts list --show-identifiers`: one `Name (IDENTIFIER)` per line. The name
    /// may itself contain parentheses, so the identifier is the last parenthesised group.
    /// Lines without a valid identifier are skipped; a repeated identifier keeps its first line.
    static func parseList(_ output: String) -> [ShortcutEntry] {
        var seen = Set<String>()
        var entries: [ShortcutEntry] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) else { continue }
            let identifier = String(line[open.upperBound..<line.index(before: line.endIndex)])
            let name = String(line[..<open.lowerBound]).trimmingCharacters(in: .whitespaces)
            guard isValidIdentifier(identifier), !name.isEmpty, seen.insert(identifier).inserted else { continue }
            entries.append(ShortcutEntry(id: identifier, name: name))
        }
        return entries
    }

    /// Shortcut identifiers are UUIDs.
    static func isValidIdentifier(_ identifier: String) -> Bool {
        identifier.count == 36 && UUID(uuidString: identifier) != nil
    }

    /// The identifier is well formed and one of the listed shortcuts.
    static func isRunnable(_ identifier: String, listed: [ShortcutEntry]) -> Bool {
        isValidIdentifier(identifier) && listed.contains { $0.id.caseInsensitiveCompare(identifier) == .orderedSame }
    }

    static func isValidInput(_ input: String?) -> Bool {
        (input?.count ?? 0) <= maximumInputLength
    }

    /// Output trimmed of surrounding whitespace and cut to the length the app shows.
    static func displayOutput(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maximumOutputLength else { return trimmed }
        return String(trimmed.prefix(maximumOutputLength)) + "…"
    }
}
