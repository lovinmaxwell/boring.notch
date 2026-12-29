//
//  ShortcutsStore.swift
//  Notchyard
//
//  The user's favourite Shortcuts and running them through the helper.
//

import Combine
import Defaults
import Foundation

extension ShortcutEntry: Defaults.Serializable {}

extension Defaults.Keys {
    /// The Shortcuts workspace (run favourite Shortcuts from the notch). Off by default.
    static let showShortcutsTab = Key<Bool>("showShortcutsTab", default: false)
    /// Favourite shortcuts, in the order they are shown.
    static let favouriteShortcuts = Key<[ShortcutEntry]>("favouriteShortcuts", default: [])
}

enum ShortcutFavourites {
    /// Adds or removes a favourite.
    static func toggling(_ entry: ShortcutEntry, in favourites: [ShortcutEntry]) -> [ShortcutEntry] {
        favourites.contains { $0.id == entry.id } ? favourites.filter { $0.id != entry.id } : favourites + [entry]
    }

    /// Favourites with the names the latest list reports (a shortcut renamed in the Shortcuts
    /// app keeps its place). Favourites missing from the list stay: the list can be incomplete
    /// while Shortcuts syncs, and running one that is gone just fails.
    static func refreshingNames(_ favourites: [ShortcutEntry], from listed: [ShortcutEntry]) -> [ShortcutEntry] {
        let names = Dictionary(listed.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return favourites.map { ShortcutEntry(id: $0.id, name: names[$0.id] ?? $0.name) }
    }
}

@MainActor
final class ShortcutsStore: ObservableObject {
    static let shared = ShortcutsStore()

    enum ListState: Equatable {
        case notLoaded, loading, loaded, unavailable
    }

    struct RunResult: Equatable {
        let shortcut: ShortcutEntry
        let succeeded: Bool
        let message: String
    }

    @Published private(set) var available: [ShortcutEntry] = []
    @Published private(set) var listState = ListState.notLoaded
    @Published private(set) var running: Set<String> = []
    @Published private(set) var lastResult: RunResult?

    private init() {}

    func refresh() async {
        guard Defaults[.showShortcutsTab], listState != .loading else { return }
        listState = .loading
        guard let listed = await XPCHelperClient.shared.listShortcuts() else {
            listState = .unavailable
            return
        }
        available = listed.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        listState = .loaded
        let refreshed = ShortcutFavourites.refreshingNames(Defaults[.favouriteShortcuts], from: listed)
        if refreshed != Defaults[.favouriteShortcuts] { Defaults[.favouriteShortcuts] = refreshed }
    }

    func run(_ entry: ShortcutEntry, input: String? = nil) {
        guard Defaults[.showShortcutsTab], !running.contains(entry.id) else { return }
        running.insert(entry.id)
        Task {
            let (succeeded, output) = await XPCHelperClient.shared.runShortcut(entry.id, input: input)
            running.remove(entry.id)
            let message: String
            if succeeded {
                message = output.isEmpty ? String(localized: "Ran \(entry.name)") : output
            } else {
                message = output.isEmpty ? String(localized: "\(entry.name) did not run") : output
            }
            lastResult = RunResult(shortcut: entry, succeeded: succeeded, message: message)
        }
    }

    func clearResult() {
        lastResult = nil
    }
}

extension XPCHelperClient {
    /// The user's shortcuts, or nil when they could not be listed.
    func listShortcuts() async -> [ShortcutEntry]? {
        do {
            let service = ensureRemoteService()
            let data: Data = try await service.withContinuation { service, continuation in
                service.listShortcuts { continuation.resume(returning: $0) }
            }
            guard !data.isEmpty else { return nil }
            return try? JSONDecoder().decode([ShortcutEntry].self, from: data)
        } catch {
            return nil
        }
    }

    func runShortcut(_ identifier: String, input: String?) async -> (Bool, String) {
        guard ShortcutsCommand.isValidIdentifier(identifier), ShortcutsCommand.isValidInput(input) else {
            return (false, "")
        }
        do {
            let service = ensureRemoteService()
            return try await service.withContinuation { service, continuation in
                service.runShortcut(identifier, input: input) { succeeded, output in
                    continuation.resume(returning: (succeeded, output))
                }
            }
        } catch {
            return (false, "")
        }
    }
}
