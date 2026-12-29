//
//  ScriptsViews.swift
//  Notchyard
//
//  The Scripts workspace in the notch, the Scripts window, and the favourites widget.
//

import AppKit
import Defaults
import SwiftUI

/// Notch workspace: every script with a Run button, the selected script's last output beside it.
struct ScriptsView: View {
    @ObservedObject private var library = ScriptLibrary.shared
    @ObservedObject private var runner = ScriptRunner.shared
    @State private var selection: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Scripts")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    Button { ScriptsWindow.show() } label: {
                        Image(systemName: "macwindow")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .help(Text("Open the Scripts window"))
                }
                if library.entries.isEmpty {
                    Text("Put scripts in the scripts folder to run them here.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.4))
                    Button("Open scripts folder") { library.openFolder() }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.effectiveAccent)
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(sortedEntries) { entry in
                                ScriptRow(entry: entry, isSelected: entry.fileName == selectedName) {
                                    selection = entry.fileName
                                }
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
            .frame(width: 230)

            ScriptOutputPanel(result: selectedName.flatMap { runner.results[$0] }, dark: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { library.reload() }
    }

    /// Favourites first, then the rest by name.
    private var sortedEntries: [ScriptEntry] {
        let favorites = library.favorites
        return favorites + library.entries.filter { !favorites.contains($0) }
    }

    private var selectedName: String? {
        selection ?? runner.results.max { $0.value.startedAt < $1.value.startedAt }?.key
    }
}

private struct ScriptRow: View {
    let entry: ScriptEntry
    let isSelected: Bool
    let select: () -> Void
    @ObservedObject private var library = ScriptLibrary.shared
    @ObservedObject private var runner = ScriptRunner.shared

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: entry.kind.symbol)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 14)
            Text(entry.name)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
            if library.isFavorite(entry) {
                Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(.yellow.opacity(0.8))
            }
            Spacer(minLength: 0)
            ScriptStatusIcon(result: runner.results[entry.fileName])
            Button {
                select()
                runner.run(entry)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.white.opacity(runner.isRunning(entry) ? 0.3 : 0.9)))
            }
            .buttonStyle(.plain)
            .disabled(runner.isRunning(entry))
            .help(Text("Run \(entry.name)"))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(isSelected ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .contextMenu {
            Button(library.isFavorite(entry) ? "Remove from favourites" : "Add to favourites") { library.toggleFavorite(entry) }
        }
    }
}

struct ScriptStatusIcon: View {
    let result: ScriptRunResult?

    var body: some View {
        switch result?.status {
        case .running:
            ProgressView().controlSize(.mini)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 11))
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).font(.system(size: 11))
        case nil:
            EmptyView()
        }
    }
}

/// The latest output and result of a script.
struct ScriptOutputPanel: View {
    let result: ScriptRunResult?
    let dark: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let result {
                HStack(spacing: 6) {
                    ScriptStatusIcon(result: result)
                    Text(result.statusText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(primary)
                        .lineLimit(2)
                    Spacer()
                    if let finished = result.finishedAt {
                        Text(finished, format: .dateTime.hour().minute().second())
                            .font(.system(size: 10))
                            .foregroundStyle(secondary)
                    }
                }
                ScrollView {
                    Text(result.output.isEmpty ? String(localized: "No output") : result.output)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(result.output.isEmpty ? secondary : primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("Run a script to see its output here.")
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(dark ? Color.white.opacity(0.05) : Color.primary.opacity(0.05)))
    }

    private var primary: Color { dark ? .white.opacity(0.9) : .primary }
    private var secondary: Color { dark ? .white.opacity(0.4) : .secondary }
}

/// The Scripts window: list, favourites, run, output, and the folder.
enum ScriptsWindow {
    @MainActor
    static func show() {
        ProductivityWindow.show(
            identifier: "scripts",
            title: String(localized: "Scripts", comment: "Scripts window title"),
            size: CGSize(width: 720, height: 460),
            minSize: CGSize(width: 560, height: 340)
        ) {
            ScriptsWindowView()
        }
    }
}

struct ScriptsWindowView: View {
    @ObservedObject private var library = ScriptLibrary.shared
    @ObservedObject private var runner = ScriptRunner.shared
    @Default(.scriptsEnabled) private var enabled
    @State private var selection: String?

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 8) {
                List(selection: $selection) {
                    ForEach(library.entries) { entry in
                        HStack {
                            Image(systemName: entry.kind.symbol).foregroundStyle(.secondary).frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name)
                                Text(entry.kind.title).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            ScriptStatusIcon(result: runner.results[entry.fileName])
                            Button { library.toggleFavorite(entry) } label: {
                                Image(systemName: library.isFavorite(entry) ? "star.fill" : "star")
                                    .foregroundStyle(library.isFavorite(entry) ? Color.yellow : Color.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(Text("Show in the Scripts widget"))
                        }
                        .tag(entry.fileName)
                    }
                }
                .overlay {
                    if let error = library.folderError, enabled {
                        Text(error)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding()
                    } else if library.entries.isEmpty {
                        Text(enabled ? "No scripts yet. Put shell scripts (executable), AppleScripts or Automator workflows in the scripts folder." : "Turn on Scripts in Settings first.")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                }
                HStack {
                    Button("Open Scripts Folder") { library.openFolder() }
                    Button { library.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .help(Text("Reload"))
                }
                .padding([.horizontal, .bottom], 10)
                .disabled(!enabled)
            }
            .frame(minWidth: 240)

            VStack(alignment: .leading, spacing: 10) {
                if let entry = library.entries.first(where: { $0.fileName == selection }) {
                    HStack {
                        Text(entry.name).font(.title3.weight(.semibold))
                        Spacer()
                        Button {
                            runner.run(entry)
                        } label: {
                            Label("Run", systemImage: "play.fill")
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(runner.isRunning(entry))
                    }
                    Text(entry.fileName).font(.caption).foregroundStyle(.secondary)
                    ScriptOutputPanel(result: runner.results[entry.fileName], dark: false)
                } else {
                    Text("Select a script")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(14)
            .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { library.reload() }
    }
}

/// Widgets workspace tile: run up to three starred scripts.
struct ScriptsWidget: View {
    @ObservedObject private var library = ScriptLibrary.shared
    @ObservedObject private var runner = ScriptRunner.shared
    @Default(.scriptsFavorites) private var favoriteNames

    var body: some View {
        WidgetTileLayout(symbol: NotchWidgetKind.scripts.symbol, title: NotchWidgetKind.scripts.title) {
            let favorites = ScriptListing.favorites(favoriteNames, in: library.entries)
            if favorites.isEmpty {
                Text("Star scripts in the Scripts window")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                ForEach(favorites.prefix(3)) { entry in
                    Button {
                        runner.run(entry)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill").font(.system(size: 8))
                            Text(entry.name).lineLimit(1)
                            Spacer(minLength: 0)
                            ScriptStatusIcon(result: runner.results[entry.fileName])
                        }
                        .font(.system(size: 11))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(runner.isRunning(entry))
                    .help(runner.results[entry.fileName]?.statusText ?? String(localized: "Run \(entry.name)"))
                }
            }
        }
        .onAppear { library.reload() }
    }
}
