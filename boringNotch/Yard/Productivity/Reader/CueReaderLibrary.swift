//
//  CueReaderLibrary.swift
//  Notchyard
//
//  The script library window: write, paste or import scripts, then read one in the panel
//  under the notch. Also the small widget that starts the latest script from the notch.
//

import AppKit
import Defaults
import SwiftUI

@MainActor
final class CueReaderLibraryModel: ObservableObject {
    static let shared = CueReaderLibraryModel()
    @Published var selection: UUID?

    func show() {
        if selection == nil { selection = CueScriptStore.shared.scripts.first?.id }
        ProductivityWindow.show(
            identifier: "cueReaderLibrary",
            title: String(localized: "Cue Reader Scripts", comment: "Script library window title"),
            size: CGSize(width: 780, height: 520),
            minSize: CGSize(width: 580, height: 380)
        ) {
            CueReaderLibraryView()
        }
    }
}

struct CueReaderLibraryView: View {
    @ObservedObject var store: CueScriptStore = .shared
    @ObservedObject private var model = CueReaderLibraryModel.shared
    @Default(.cueReaderWordsPerMinute) private var wordsPerMinute
    @Default(.cueReaderEnabled) private var enabled

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                List(selection: $model.selection) {
                    ForEach(store.scripts) { script in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(script.title).lineLimit(1)
                            Text("\(script.wordCount) words · about \(script.minutes(atWordsPerMinute: wordsPerMinute)) min")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .tag(script.id)
                        .contextMenu {
                            Button("Delete", role: .destructive) { store.delete(script.id) }
                        }
                    }
                }
                .listStyle(.sidebar)
                HStack {
                    Button {
                        model.selection = store.create().id
                    } label: { Label("New", systemImage: "plus") }
                    Button {
                        if let id = store.importFiles() { model.selection = id }
                    } label: { Label("Import…", systemImage: "square.and.arrow.down") }
                }
                .padding(.bottom, 10)
            }
            .frame(width: 240)

            Divider()

            if let id = model.selection, let script = store.script(id) {
                CueScriptEditor(script: script, enabled: enabled, store: store)
                    .id(id)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "text.alignleft").font(.largeTitle).foregroundStyle(.tertiary)
                    Text("Write or import a script to read it under the notch.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct CueScriptEditor: View {
    let script: CueScript
    let enabled: Bool
    @ObservedObject var store: CueScriptStore
    @State private var title = ""
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Title", text: $title)
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                    .onChange(of: title) { _, new in store.update(script.id, title: new) }
                Spacer()
                Button {
                    store.save()
                    if let current = store.script(script.id) { CueReaderPanelController.shared.open(current) }
                } label: {
                    Label("Read under the notch", systemImage: "play.fill")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!enabled || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(enabled ? Text("Show this script in the reading panel") : Text("Turn on the Cue Reader in Settings first"))
                Button(role: .destructive) {
                    store.delete(script.id)
                    CueReaderLibraryModel.shared.selection = store.scripts.first?.id
                } label: { Image(systemName: "trash") }
                .help(Text("Delete"))
            }
            TextEditor(text: $text)
                .font(.system(size: 15))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
                .onChange(of: text) { _, new in store.update(script.id, text: new) }
        }
        .padding(16)
        .onAppear {
            title = script.title
            text = script.text
        }
    }
}

/// Widgets workspace tile: read the latest script or open the library.
struct CueReaderWidget: View {
    @ObservedObject private var store = CueScriptStore.shared

    var body: some View {
        WidgetTileLayout(symbol: "text.alignleft", title: NotchWidgetKind.cueReader.title) {
            if let script = store.scripts.first {
                Button {
                    CueReaderPanelController.shared.open(script)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill").font(.system(size: 8))
                        Text(script.title).lineLimit(1)
                    }
                    .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help(Text("Read under the notch"))
            }
            Button("Scripts…") { CueReaderLibraryModel.shared.show() }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}
