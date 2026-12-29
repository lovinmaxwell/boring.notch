//
//  FloatingHolderView.swift
//  Notchyard
//
//  Content of a floating holder: a drop well, the held files, and Keep,
//  Share (AirDrop when available) and Convert.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import SwiftUI

struct FloatingHolderView: View {
    @ObservedObject var model: FloatingHolderModel
    let presentation: FloatingHolderPresentation
    let onClose: () -> Void

    @ObservedObject private var quickShare = QuickShareService.shared
    @State private var anchorView: NSView?

    private var shareProvider: QuickShareProvider {
        quickShare.availableProviders.first { $0.id == QuickShareProvider.airDropId } ?? .systemShareMenu
    }

    var body: some View {
        VStack(spacing: 6) {
            well
            if !model.isEmpty {
                actionBar
                    .transition(.opacity)
            }
        }
        .padding(12)
        .frame(width: presentation.size.width, height: presentation.size.height)
        .background(.black)
        .background(FloatingHolderAnchor(view: $anchorView))
        .scaleEffect(presentation.isShown ? 1 : 0.9, anchor: presentation.anchor)
        .animation(.smooth(duration: 0.2), value: model.isEmpty)
    }

    // MARK: Well

    private var well: some View {
        RoundedRectangle(cornerRadius: 16)
            .stroke(
                model.isTargeted ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.1),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
            )
            .overlay { wellContent.padding(model.isEmpty ? 16 : 8) }
            .onDrop(of: ShelfDropService.supportedContentTypes, isTargeted: $model.isTargeted) { providers in
                model.receivedDrop = true
                Task {
                    let items = await ShelfDropService.items(from: providers)
                    model.add(items)
                    // Nothing usable came out of the drop.
                    if model.isEmpty { onClose() }
                }
                return true
            }
    }

    @ViewBuilder
    private var wellContent: some View {
        if model.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.down")
                    .symbolVariant(.fill)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white, .gray)
                    .imageScale(.large)
                Text("Drop files here")
                    .foregroundStyle(.gray)
                    .font(.system(.title3, design: .rounded))
                    .fontWeight(.medium)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.items) { item in
                        FloatingHolderItemView(item: item) { moved in
                            if moved { model.removeAfterDrag(item) }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .scrollIndicators(.never)
            .overlay(alignment: .bottomTrailing) {
                if model.items.count > FloatingDropTargetPlacement.visibleItemLimit {
                    Text("\(model.items.count) items")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: Capsule())
                        .allowsHitTesting(false)
                }
            }
        }
    }

    // MARK: Actions

    private var actionBar: some View {
        HStack(spacing: 6) {
            actionButton("Keep", systemImage: "tray.and.arrow.down.fill", help: "Move to the Shelf") {
                model.keepOnShelf()
            }
            actionButton(
                shareProvider.id == QuickShareProvider.airDropId ? "AirDrop" : "Share",
                systemImage: shareProvider.id == QuickShareProvider.airDropId ? "dot.radiowaves.left.and.right" : "square.and.arrow.up",
                help: "Send these files"
            ) {
                share()
            }
            actionButton("Convert", systemImage: "arrow.triangle.2.circlepath", help: "Convert to another format; results go to the Shelf") {
                FileConversionMenu.present(for: model.fileURLs, in: anchorView)
            }
            .disabled(model.fileURLs.isEmpty)
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .help("Close and forget these files")
            .accessibilityLabel(Text("Close holder"))
        }
        .frame(height: FloatingHolderLayout.actionBarHeight - 6)
    }

    private func actionButton(
        _ title: LocalizedStringKey,
        systemImage: String,
        help: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help(Text(help))
    }

    private func share() {
        let payload: [Any] = model.items.compactMap { item in
            switch item.kind {
            case .file: item.fileURL
            case .link(let url): url
            case .text(let string): string as NSString
            }
        }
        guard !payload.isEmpty else { return }
        Task { await quickShare.shareFilesOrText(payload, using: shareProvider, from: anchorView) }
    }
}

/// One held file. Dragging it somewhere that accepts it takes it out of the holder;
/// a drag that is refused leaves it where it is.
struct FloatingHolderItemView: View {
    let item: ShelfItem
    let onDragEnded: (_ moved: Bool) -> Void

    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: thumbnail ?? item.icon)
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56)
            Text(item.displayName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
        }
        .frame(width: 100)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .overlay(FloatingHolderDragSource(item: item, preview: thumbnail ?? item.icon, onDragEnded: onDragEnded))
        .task(id: item.id) {
            guard let url = item.fileURL,
                  let image = await ThumbnailService.shared.thumbnail(for: url, size: CGSize(width: 56, height: 56)) else { return }
            thumbnail = NSImage(cgImage: image, size: CGSize(width: 56, height: 56))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct FloatingHolderDragSource: NSViewRepresentable {
    let item: ShelfItem
    let preview: NSImage
    let onDragEnded: (Bool) -> Void

    func makeNSView(context: Context) -> SourceView { SourceView() }

    func updateNSView(_ view: SourceView, context: Context) {
        view.item = item
        view.preview = preview
        view.onDragEnded = onDragEnded
    }

    final class SourceView: NSView, NSDraggingSource {
        var item: ShelfItem?
        var preview: NSImage?
        var onDragEnded: ((Bool) -> Void)?
        private var mouseDownEvent: NSEvent?
        private var accessedURL: URL?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        // Keeps a press on an item from moving the window instead of dragging the item.
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            mouseDownEvent = event
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDownEvent, let item else { return }
            let distance = hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y)
            guard distance > 3, let writer = writer(for: item) else { return }
            mouseDownEvent = nil
            let draggingItem = NSDraggingItem(pasteboardWriter: writer)
            let image = preview ?? item.icon
            draggingItem.setDraggingFrame(NSRect(origin: .zero, size: CGSize(width: 56, height: 56)), contents: image)
            beginDraggingSession(with: [draggingItem], event: start, source: self)
        }

        private func writer(for item: ShelfItem) -> (any NSPasteboardWriting)? {
            switch item.kind {
            case .file:
                guard let url = item.fileURL else { return nil }
                if url.startAccessingSecurityScopedResource() { accessedURL = url }
                return url as NSURL
            case .text(let string):
                return string as NSString
            case .link(let url):
                return url as NSURL
            }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            [.copy, .move, .generic]
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            accessedURL?.stopAccessingSecurityScopedResource()
            accessedURL = nil
            // Dropped back on its own holder: it is still here.
            let backHome = window?.frame.contains(screenPoint) ?? false
            onDragEnded?(!operation.isEmpty && !backHome)
        }
    }
}

private struct FloatingHolderAnchor: NSViewRepresentable {
    @Binding var view: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { self.view = view }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
