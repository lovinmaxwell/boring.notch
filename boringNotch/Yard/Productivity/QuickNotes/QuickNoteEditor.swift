//
//  QuickNoteEditor.swift
//  Notchyard
//
//  The quick notes window: the notes on the left, a rich-text editor (NSTextView) on the
//  right with bold, italic, bullet and numbered lists and checkboxes. Click a checkbox to
//  tick it. Changes save on their own.
//

import AppKit
import Defaults
import SwiftUI

@MainActor
final class QuickNoteEditorModel: ObservableObject {
    static let shared = QuickNoteEditorModel()

    @Published var selection: UUID?
    fileprivate weak var textView: NSTextView?

    func show(note id: UUID? = nil) {
        if let id { selection = id }
        if selection == nil || QuickNoteStore.shared.note(selection!) == nil {
            selection = QuickNoteStore.shared.notes.first?.id
        }
        ProductivityWindow.show(
            identifier: "quickNotes",
            title: String(localized: "Quick Notes", comment: "Quick notes window title"),
            size: CGSize(width: 760, height: 520),
            minSize: CGSize(width: 560, height: 360)
        ) {
            QuickNotesWindowView()
        }
    }

    func newNote() {
        selection = QuickNoteStore.shared.create().id
        DispatchQueue.main.async { [weak self] in
            guard let textView = self?.textView else { return }
            textView.window?.makeFirstResponder(textView)
        }
    }

    // MARK: - Formatting

    func toggleTrait(_ trait: NSFontTraitMask) {
        guard let textView else { return }
        let selected = textView.selectedRange()
        if selected.length == 0 {
            let font = (textView.typingAttributes[.font] as? NSFont) ?? QuickNoteText.bodyFont
            let manager = NSFontManager.shared
            textView.typingAttributes[.font] = manager.traits(of: font).contains(trait)
                ? manager.convert(font, toNotHaveTrait: trait)
                : manager.convert(font, toHaveTrait: trait)
            return
        }
        replace { text, range in
            QuickNoteText.toggleTrait(trait, in: text, range: range)
            return range
        }
    }

    func toggleList(_ style: QuickNoteText.ListStyle) {
        replace { QuickNoteText.toggleList(style, in: $0, range: $1) }
    }

    func toggleChecklist() {
        replace { QuickNoteText.toggleChecklist(in: $0, range: $1) }
    }

    /// Applies an edit to a copy of the text and swaps it in as one undoable change.
    private func replace(_ change: (NSMutableAttributedString, NSRange) -> NSRange) {
        guard let textView, let storage = textView.textStorage else { return }
        let copy = NSMutableAttributedString(attributedString: storage)
        let selection = change(copy, textView.selectedRange())
        let whole = NSRange(location: 0, length: storage.length)
        guard textView.shouldChangeText(in: whole, replacementString: copy.string) else { return }
        storage.replaceCharacters(in: whole, with: copy)
        textView.didChangeText()
        let clamped = NSRange(location: min(selection.location, storage.length), length: min(selection.length, max(0, storage.length - selection.location)))
        textView.setSelectedRange(clamped)
    }
}

struct QuickNotesWindowView: View {
    @ObservedObject var store: QuickNoteStore = .shared
    @ObservedObject private var model = QuickNoteEditorModel.shared
    @State private var query = ""

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    TextField("Search notes", text: $query)
                        .textFieldStyle(.roundedBorder)
                    Button { model.newNote() } label: { Image(systemName: "square.and.pencil") }
                        .buttonStyle(.borderless)
                        .help(Text("New note"))
                        .keyboardShortcut("n", modifiers: .command)
                }
                List(selection: $model.selection) {
                    ForEach(store.search(query)) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title).font(.headline).lineLimit(1)
                            HStack(spacing: 6) {
                                Text(note.modifiedAt, format: .dateTime.month(.abbreviated).day())
                                    .foregroundStyle(.secondary)
                                Text(note.snippet).foregroundStyle(.tertiary).lineLimit(1)
                            }
                            .font(.caption)
                        }
                        .padding(.vertical, 2)
                        .tag(note.id)
                        .contextMenu {
                            Button("Delete", role: .destructive) { store.delete(note.id) }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
            .padding(10)
            .frame(width: 240)

            Divider()

            if let id = model.selection, store.note(id) != nil {
                VStack(spacing: 0) {
                    formattingBar(for: id)
                    Divider()
                    QuickNoteTextView(noteID: id, store: store)
                        .id(id)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "note.text").font(.largeTitle).foregroundStyle(.tertiary)
                    Text("No note selected").foregroundStyle(.secondary)
                    Button("New note") { model.newNote() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 560, minHeight: 360)
    }

    private func formattingBar(for id: UUID) -> some View {
        HStack(spacing: 4) {
            formatButton("bold", help: "Bold (⌘B)") { model.toggleTrait(.boldFontMask) }
                .keyboardShortcut("b", modifiers: .command)
            formatButton("italic", help: "Italic (⌘I)") { model.toggleTrait(.italicFontMask) }
                .keyboardShortcut("i", modifiers: .command)
            Divider().frame(height: 16).padding(.horizontal, 4)
            formatButton("list.bullet", help: "Bulleted list") { model.toggleList(.bullet) }
            formatButton("list.number", help: "Numbered list") { model.toggleList(.numbered) }
            formatButton("checklist", help: "Checkboxes") { model.toggleChecklist() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Spacer()
            formatButton("trash", help: "Delete note") {
                store.delete(id)
                model.selection = store.notes.first?.id
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func formatButton(_ icon: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 24, height: 20)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

/// NSTextView editor bound to one note.
struct QuickNoteTextView: NSViewRepresentable {
    let noteID: UUID
    var store: QuickNoteStore = .shared

    func makeCoordinator() -> Coordinator { Coordinator(noteID: noteID, store: store) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        let checklistView = ChecklistTextView(frame: textView.frame, textContainer: textView.textContainer)
        checklistView.autoresizingMask = textView.autoresizingMask
        checklistView.minSize = textView.minSize
        checklistView.maxSize = textView.maxSize
        checklistView.isVerticallyResizable = true
        checklistView.isHorizontallyResizable = false
        scrollView.documentView = checklistView

        checklistView.isRichText = true
        checklistView.allowsUndo = true
        checklistView.usesFontPanel = false
        checklistView.isAutomaticQuoteSubstitutionEnabled = false
        checklistView.textContainerInset = NSSize(width: 14, height: 12)
        checklistView.font = QuickNoteText.bodyFont
        checklistView.textColor = .textColor
        checklistView.drawsBackground = true
        checklistView.backgroundColor = .textBackgroundColor
        checklistView.typingAttributes = [.font: QuickNoteText.bodyFont, .foregroundColor: NSColor.textColor]
        if let note = store.note(noteID) {
            let text = NSMutableAttributedString(attributedString: note.attributed)
            text.addAttribute(.foregroundColor, value: NSColor.textColor, range: NSRange(location: 0, length: text.length))
            checklistView.textStorage?.setAttributedString(text)
        }
        checklistView.delegate = context.coordinator
        QuickNoteEditorModel.shared.textView = checklistView
        DispatchQueue.main.async { checklistView.window?.makeFirstResponder(checklistView) }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        if let textView = nsView.documentView as? NSTextView {
            QuickNoteEditorModel.shared.textView = textView
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let noteID: UUID
        let store: QuickNoteStore

        init(noteID: UUID, store: QuickNoteStore) {
            self.noteID = noteID
            self.store = store
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let text = textView.attributedString()
            MainActor.assumeIsolated {
                store.update(noteID, attributed: text)
            }
        }
    }
}

/// Ticks a checkbox character when it is clicked instead of moving the caret there.
final class ChecklistTextView: NSTextView {
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let storage = textStorage, let layoutManager, let textContainer {
            let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            var fraction: CGFloat = 0
            let glyph = layoutManager.glyphIndex(for: containerPoint, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
            let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
            let index = layoutManager.characterIndexForGlyph(at: glyph)
            if glyphRect.contains(containerPoint), index < storage.length {
                let copy = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: NSRange(location: index, length: 1)))
                if QuickNoteText.toggleCheckbox(at: 0, in: copy) {
                    let range = NSRange(location: index, length: 1)
                    if shouldChangeText(in: range, replacementString: copy.string) {
                        storage.replaceCharacters(in: range, with: copy)
                        didChangeText()
                    }
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }
}
