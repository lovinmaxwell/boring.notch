//
//  RunShortcutsSettingsView.swift
//  Notchyard
//
//  Settings for the Shortcuts workspace: switch it on and pick favourite Shortcuts.
//

import Defaults
import SwiftUI

struct RunShortcutsSettingsView: View {
    @ObservedObject private var store = ShortcutsStore.shared
    @Default(.showShortcutsTab) private var enabled
    @Default(.favouriteShortcuts) private var favourites
    @State private var filter = ""

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showShortcutsTab) {
                    Text("Shortcuts workspace")
                }
                .settingsSearchAnchor(SearchKey.showShortcutsTab)
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("Runs your favourite Shortcuts from the notch and from the Widgets workspace. Notchyard's helper runs Apple's shortcuts command to read the names of your shortcuts and to run the ones you pick; it reads nothing else. A shortcut runs with your permissions, as it does from the Shortcuts app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if enabled {
                Section {
                    if favourites.isEmpty {
                        Text("No favourites yet. Pick some below.")
                            .foregroundStyle(.secondary)
                    } else {
                        List {
                            ForEach(favourites) { entry in
                                HStack {
                                    Image(systemName: "line.3.horizontal")
                                        .foregroundStyle(.tertiary)
                                    Text(entry.name)
                                    Spacer()
                                    Button {
                                        favourites = ShortcutFavourites.toggling(entry, in: favourites)
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Text("Remove \(entry.name)"))
                                }
                            }
                            .onMove { favourites.move(fromOffsets: $0, toOffset: $1) }
                        }
                        .frame(minHeight: 60)
                    }
                } header: {
                    Text("Favourites")
                } footer: {
                    Text("Drag to reorder. The first two also show on the Shortcuts widget.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .settingsSearchAnchor(SearchKey.favourites)

                Section {
                    allShortcuts
                } header: {
                    HStack {
                        Text("Your Shortcuts")
                        Spacer()
                        Button("Reload") { Task { await store.refresh() } }
                            .controlSize(.small)
                            .disabled(store.listState == .loading)
                    }
                }
            }
        }
        .task(id: enabled) {
            if enabled { await store.refresh() }
        }
    }

    @ViewBuilder
    private var allShortcuts: some View {
        switch store.listState {
        case .notLoaded, .loading:
            HStack {
                ProgressView().controlSize(.small)
                Text("Reading your shortcuts…").foregroundStyle(.secondary)
            }
        case .unavailable:
            Text("Your shortcuts could not be read. The helper may have stopped; try Reload.")
                .foregroundStyle(.secondary)
        case .loaded where store.available.isEmpty:
            Text("You have no shortcuts yet. Make some in the Shortcuts app.")
                .foregroundStyle(.secondary)
        case .loaded:
            TextField("Filter", text: $filter)
                .textFieldStyle(.roundedBorder)
            ForEach(filtered) { entry in
                Toggle(isOn: Binding(
                    get: { favourites.contains { $0.id == entry.id } },
                    set: { _ in favourites = ShortcutFavourites.toggling(entry, in: favourites) }
                )) {
                    Text(entry.name)
                }
            }
        }
    }

    private var filtered: [ShortcutEntry] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.available }
        return store.available.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    enum SearchKey: String, SettingsSearchKey {
        case showShortcutsTab
        case favourites

        static let tab = SettingsTab.runShortcuts

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showShortcutsTab: .init("Shortcuts workspace", section: "Shortcuts", keywords: ["Shortcuts app", "Automation", "Run"])
            case .favourites: .init("Favourite Shortcuts", section: "Favourites", keywords: ["Shortcuts app", "Widget"])
            }
        }
    }
}
