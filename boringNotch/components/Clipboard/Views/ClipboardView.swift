//
//  ClipboardView.swift
//  boringNotch
//

import AppKit
import Defaults
import SwiftUI

struct ClipboardView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var store: ClipboardStore
    @StateObject private var model: ClipboardBrowserModel
    @Default(.clipboardHistoryEnabled) private var isEnabled

    @FocusState private var searchFocused: Bool
    @State private var hostWindow: BoringNotchSkyLightWindow?

    /// Cards are wider than the Shelf's 105pt because text is the dominant kind here and four
    /// readable lines is the whole point.
    private let cardWidth: CGFloat = 150
    private let spacing: CGFloat = 8

    @State private var confirmingClear = false
    @State private var clearConfirmTask: Task<Void, Never>?

    init(store: ClipboardStore = .shared) {
        _store = ObservedObject(wrappedValue: store)
        _model = StateObject(wrappedValue: ClipboardBrowserModel(store: store))
    }

    var body: some View {
        panel
            .transaction { $0.animation = vm.animation }
            .background(ClipboardHostWindowReader { hostWindow = $0 as? BoringNotchSkyLightWindow })
            // Typing in the search field needs the notch window to be key; give it back as
            // soon as the field loses focus so the notch never holds the keyboard otherwise.
            .onChange(of: searchFocused) { _, focused in
                hostWindow?.wantsKeyForTextInput = focused
            }
            .onDisappear {
                hostWindow?.wantsKeyForTextInput = false
            }
    }

    private var panel: some View {
        RoundedRectangle(cornerRadius: 16)
            // Solid fill rather than the Shelf's dashed stroke: dashes read as "drop target",
            // and this panel accepts no drops.
            .fill(Color.white.opacity(0.05))
            .overlay {
                VStack(spacing: 8) {
                    if isEnabled && (!store.isEmpty || model.editor != nil) {
                        header
                    }
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(12)
            }
    }

    private var header: some View {
        HStack(spacing: 6) {
            ClipboardSearchField(model: model, focus: $searchFocused)
                .frame(maxWidth: 220)
            ClipboardTypeMenu(model: model)
            ClipboardScopeMenu(model: model, store: store)
            Spacer(minLength: 0)
            clearAllButton
        }
    }

    @ViewBuilder
    private var content: some View {
        if !isEnabled {
            disabledState
        } else if store.isEmpty {
            emptyState
        } else {
            let items = model.visibleItems
            if items.isEmpty {
                noMatchesState
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: spacing) {
                        ForEach(items) { item in
                            ClipboardItemCard(
                                item: item, width: cardWidth, model: model, store: store,
                                onActivate: activate)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    private var noMatchesState: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .imageScale(.large)
                .foregroundStyle(.gray)
            Text("No matching items")
                .foregroundStyle(.gray)
                .font(.system(.callout, design: .rounded))
                .fontWeight(.medium)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "clipboard")
                .symbolVariant(.fill)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white, .gray)
                .imageScale(.large)

            Text("Copied items will appear here")
                .foregroundStyle(.gray)
                .font(.system(.title3, design: .rounded))
                .fontWeight(.medium)
        }
    }

    private var disabledState: some View {
        VStack(spacing: 10) {
            Image(systemName: "clipboard")
                .symbolVariant(.fill)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white, .gray)
                .imageScale(.large)

            Text("Clipboard history is off")
                .foregroundStyle(.gray)
                .font(.system(.title3, design: .rounded))
                .fontWeight(.medium)

            Button("Open Settings") {
                DispatchQueue.main.async {
                    SettingsWindowController.shared.showWindow()
                }
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(Color.effectiveAccent)
        }
    }

    /// Click: the card has copied the item. With "Paste into the active app" on, close the
    /// notch and paste; the checkmark shows briefly first so you can see what was picked.
    private func activate(_ item: ClipboardItem) {
        guard ClipboardActionService.pastesOnSelect else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            vm.close()
            ClipboardActionService.pasteIntoFrontmostApp()
        }
    }

    /// Two-stage inline confirm. A `.confirmationDialog` would be orphaned here — the notch
    /// closes on mouse-exit and would leave the dialog stranded. Pinned items stay.
    private var clearAllButton: some View {
        Button {
            if confirmingClear {
                clearConfirmTask?.cancel()
                confirmingClear = false
                ClipboardActionService.clearUnpinned()
            } else {
                confirmingClear = true
                clearConfirmTask?.cancel()
                clearConfirmTask = Task {
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    withAnimation { confirmingClear = false }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "trash")
                Text(confirmingClear ? "Confirm?" : "Clear")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(confirmingClear ? Color.red : Color.gray)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(String(localized: "Clears every item that is not pinned", comment: "Clipboard clear button tooltip"))
        .animation(.easeInOut(duration: 0.15), value: confirmingClear)
    }
}

// MARK: - Card

/// One history entry. Used by the notch tab and the bottom strip; a click copies it and then
/// hands it to `onActivate`, which decides whether to paste.
struct ClipboardItemCard: View {
    let item: ClipboardItem
    let width: CGFloat
    @ObservedObject var model: ClipboardBrowserModel
    @ObservedObject var store: ClipboardStore
    /// Keyboard selection in the bottom strip.
    var isSelected = false
    /// Shown as ⌘1…⌘9 in the bottom strip.
    var number: Int?
    let onActivate: (ClipboardItem) -> Void

    @Default(.enableHaptics) private var enableHaptics

    @State private var thumbnail: NSImage?
    @State private var isHovering = false
    @State private var justCopied = false
    @State private var copyFeedback = false
    @State private var resetCopiedTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            content(for: item.kind)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(8)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(background)
        .overlay {
            if justCopied {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.black.opacity(0.55))
                    .overlay {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.effectiveAccent)
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .scaleEffect(justCopied ? 0.96 : 1)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) { isHovering = hovering }
        }
        .overlay(alignment: .bottomTrailing) {
            if let number, number <= 9 {
                Text("⌘\(number)")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .padding(6)
            }
        }
        .onTapGesture(perform: select)
        .contextMenu { contextMenu }
        .sensoryFeedback(.success, trigger: copyFeedback)
        .animation(.easeInOut(duration: 0.15), value: justCopied)
        .task(id: item.id) {
            thumbnail = await ClipboardThumbnailCache.shared.thumbnail(for: item)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: item.iconSymbolName)
                .font(.system(size: 10))
                .foregroundStyle(.gray)
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.effectiveAccent)
            }

            if isHovering {
                Spacer(minLength: 0)
                Button {
                    ClipboardActionService.delete(item)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.gray)
                }
                .buttonStyle(.plain)
            } else {
                Text(item.createdAt, style: .relative)
                    .font(.system(size: 9))
                    .foregroundStyle(.gray)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 14)
    }

    // MARK: Body

    @ViewBuilder
    private func content(for kind: ClipboardItemKind) -> some View {
        switch kind {
        case .text where item.detectedColor != nil:
            let color = item.detectedColor ?? ClipboardColor(red: 0, green: 0, blue: 0)
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.color)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.white.opacity(0.15), lineWidth: 1)
                    }
                    .frame(maxHeight: .infinity)
                Text(item.previewText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

        case .text:
            Text(item.previewText)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(4)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)

        case .link(let url):
            VStack(alignment: .leading, spacing: 1) {
                Text(url.host ?? url.absoluteString)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                if !url.path.isEmpty && url.path != "/" {
                    Text(url.path)
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                        .lineLimit(2)
                }
            }

        case .image:
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .imageScale(.large)
                        .foregroundStyle(.gray)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

        case .files(let refs):
            HStack(spacing: 6) {
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "doc").imageScale(.large).foregroundStyle(.gray)
                    }
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 1) {
                    Text(refs.first?.name ?? "")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(2)
                        .truncationMode(.middle)
                    if refs.count > 1 {
                        Text("+\(refs.count - 1) more")
                            .font(.system(size: 9))
                            .foregroundStyle(.gray)
                    }
                }
            }
        }
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.white.opacity(isHovering || isSelected ? 0.12 : 0.06))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.effectiveAccent
                            : isHovering ? Color.effectiveAccent.opacity(0.6) : .clear,
                        lineWidth: isSelected ? 2 : 1
                    )
            }
    }

    // MARK: Context menu

    @ViewBuilder
    private var contextMenu: some View {
        Button("Copy") { copy() }

        if case .link = item.kind {
            Button("Open Link") { ClipboardActionService.openLink(item) }
        }

        if case .files = item.kind {
            Button("Reveal in Finder") { ClipboardActionService.revealInFinder(item) }
            Button("Copy Path") { ClipboardActionService.copyPath(item) }
        }

        Divider()

        ClipboardItemOrganizeMenu(item: item, model: model, store: store)

        Divider()

        Button("Delete", role: .destructive) { ClipboardActionService.delete(item) }
    }

    // MARK: Actions

    /// Click: copy, then let the surface decide whether to paste.
    private func select() {
        copy()
        onActivate(item)
    }

    /// Deliberately does not reorder the list. Move-to-front would make alternating pastes of
    /// two entries shuffle under the cursor.
    private func copy() {
        ClipboardActionService.copy(item)

        if enableHaptics { copyFeedback.toggle() }

        justCopied = true
        resetCopiedTask?.cancel()
        resetCopiedTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            justCopied = false
        }
    }
}
