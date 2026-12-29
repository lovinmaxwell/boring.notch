//
//  QuickNotesView.swift
//  Notchyard
//
//  The Quick Notes workspace: jot a line to start a note, browse the notes, tick their
//  checkboxes, and open the editor window for formatting.
//

import AppKit
import Defaults
import SwiftUI

struct QuickNotesView: View {
    @ObservedObject var store: QuickNoteStore = .shared
    @State private var selection: UUID?
    @State private var draft = ""
    @FocusState private var draftFocused: Bool

    private var selected: QuickNote? {
        selection.flatMap(store.note) ?? store.notes.first
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                captureField
                if store.notes.isEmpty {
                    Text("Type a line and press Return to start a note.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.4))
                        .padding(.top, 4)
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(store.notes) { note in
                                noteRow(note)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
            .frame(width: 200)

            if let note = selected {
                notePreview(note)
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onDisappear { notchWindow?.wantsKeyForTextInput = false }
    }

    private var captureField: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.and.pencil")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.45))
            TextField("Jot something…", text: $draft)
                .textFieldStyle(.plain)
                .font(.callout)
                .foregroundStyle(.white)
                .focused($draftFocused)
                .onSubmit(addDraft)
                .onChange(of: draftFocused) { _, focused in
                    if focused, let window = notchWindow {
                        window.wantsKeyForTextInput = true
                        window.makeKey()
                    }
                }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
        .onTapGesture {
            if let window = notchWindow {
                window.wantsKeyForTextInput = true
                window.makeKey()
            }
            draftFocused = true
        }
    }

    private func noteRow(_ note: QuickNote) -> some View {
        let isSelected = note.id == selected?.id
        return Button {
            selection = note.id
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(note.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(isSelected ? 1 : 0.8))
                    .lineLimit(1)
                Text(note.snippet.isEmpty ? note.modifiedAt.formatted(date: .abbreviated, time: .shortened) : note.snippet)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(isSelected ? 0.12 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open in editor") { QuickNoteEditorModel.shared.show(note: note.id) }
            Button("Delete", role: .destructive) { store.delete(note.id) }
        }
    }

    private func notePreview(_ note: QuickNote) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(note.modifiedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
                Spacer()
                Button {
                    QuickNoteEditorModel.shared.show(note: note.id)
                } label: {
                    Label("Edit", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help(Text("Open in the editor window with formatting"))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(QuickNoteText.previewLines(of: note.plainText).enumerated()), id: \.offset) { _, line in
                        previewLine(line, noteID: note.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func previewLine(_ line: QuickNoteText.PreviewLine, noteID: UUID) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let marker = line.marker {
                Text(marker).foregroundStyle(.white.opacity(0.5))
            }
            if let checked = line.isChecked, let offset = line.checkboxOffset {
                Button {
                    store.toggleCheckbox(noteID, at: offset)
                } label: {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .foregroundStyle(.white.opacity(checked ? 0.6 : 0.85))
                }
                .buttonStyle(.plain)
            }
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(.white.opacity(line.isChecked == true ? 0.45 : 0.9))
                .strikethrough(line.isChecked == true)
        }
        .font(.system(size: 12))
    }

    private var notchWindow: BoringNotchSkyLightWindow? {
        let windows = NSApp.windows.compactMap { $0 as? BoringNotchSkyLightWindow }
        let mouse = NSEvent.mouseLocation
        return windows.first { $0.isVisible && $0.frame.contains(mouse) } ?? windows.first { $0.isVisible }
    }

    private func addDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        selection = store.create(text: text).id
        DispatchQueue.main.async {
            draft = ""
            draftFocused = true
        }
    }
}
