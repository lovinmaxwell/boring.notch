//
//  YourColoursView.swift
//  Notchyard
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  The "Your colours" window: every colour from the colour picker and the colour reader,
//  newest first, with one-click copy, an optional name, delete and export.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum YourColoursWindow {
    @MainActor
    static func show() {
        ProductivityWindow.show(
            identifier: "yourColours",
            title: String(localized: "Your colours"),
            size: CGSize(width: 640, height: 520),
            minSize: CGSize(width: 520, height: 320)
        ) {
            YourColoursView()
        }
    }
}

struct YourColoursView: View {
    @ObservedObject private var store = ColourHistoryStore.shared
    @State private var copied: String?
    @State private var confirmDeleteAll = false

    var body: some View {
        VStack(spacing: 0) {
            if store.entries.isEmpty {
                ContentUnavailableView(
                    "No colours yet",
                    systemImage: "eyedropper",
                    description: Text("Colours you pick from the screen or read from things held to it appear here.")
                )
            } else {
                List {
                    ForEach(store.entries) { entry in
                        YourColourRow(entry: entry) { text in
                            copy(text)
                        }
                    }
                }
                .listStyle(.inset)
            }
            footer
        }
        .confirmationDialog("Delete all colours?", isPresented: $confirmDeleteAll) {
            Button("Delete All", role: .destructive) { store.deleteAll() }
        } message: {
            Text("This can't be undone.")
        }
    }

    private var footer: some View {
        HStack {
            if let copied {
                Label("Copied \(copied)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Text("\(store.entries.count) colours")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu("Export") {
                Button("CSV…") { export(as: .commaSeparatedText) }
                Button("JSON…") { export(as: .json) }
            }
            .fixedSize()
            .disabled(store.entries.isEmpty)
            Button("Delete All…") { confirmDeleteAll = true }
                .disabled(store.entries.isEmpty)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copied = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if copied == text { copied = nil }
        }
    }

    private func export(as type: UTType) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = String(localized: "Your colours") + (type == .json ? ".json" : ".csv")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let entries = store.entries
        do {
            let data = type == .json ? try ColourHistoryExport.json(entries) : Data(ColourHistoryExport.csv(entries).utf8)
            try data.write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

private struct YourColourRow: View {
    let entry: ColourHistoryEntry
    let copy: (String) -> Void

    @ObservedObject private var store = ColourHistoryStore.shared
    @State private var name: String

    init(entry: ColourHistoryEntry, copy: @escaping (String) -> Void) {
        self.entry = entry
        self.copy = copy
        _name = State(initialValue: entry.name ?? "")
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(entry.colour.swiftUIColor)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.primary.opacity(0.15), lineWidth: 1))
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 4) {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.body.weight(.medium))
                    .onChange(of: name) { _, newValue in store.rename(entry.id, to: newValue) }
                HStack(spacing: 6) {
                    value(entry.colour.hex)
                    value(entry.colour.rgb)
                    value(entry.colour.oklch)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button {
                store.delete(entry.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete")
        }
        .padding(.vertical, 4)
    }

    private func value(_ text: String) -> some View {
        Button(text) { copy(text) }
            .buttonStyle(.plain)
            .font(.system(size: 11, design: .monospaced))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
            .help("Copy \(text)")
    }

    private var subtitle: String {
        let date = entry.date.formatted(date: .abbreviated, time: .shortened)
        switch entry.source {
        case .screen:
            return String(localized: "\(date) · picked from the screen")
        case .object:
            return entry.calibrated == true
                ? String(localized: "\(date) · read with the camera off · estimate")
                : String(localized: "\(date) · read with the camera off · estimate, before this Mac was calibrated")
        }
    }
}
