//
//  FloatingHolder.swift
//  Notchyard
//
//  A floating holder keeps files beside the pointer: shake (or hold Shift)
//  while dragging and one opens. Several can be open at once. Each keeps
//  what was dropped on it until the files are dragged out, kept on the
//  Shelf, or the holder is closed.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Combine
import CoreGraphics
import Foundation

@MainActor
final class FloatingHolderModel: ObservableObject, Identifiable {
    let id = UUID()
    @Published private(set) var items: [ShelfItem] = []
    @Published var isTargeted = false
    /// Set by a drop on this holder; read when the drag that opened it ends.
    var receivedDrop = false

    var isEmpty: Bool { items.isEmpty }

    /// Files only; text and links cannot be converted.
    var fileURLs: [URL] { items.compactMap(\.fileURL) }

    func add(_ newItems: [ShelfItem]) {
        var seen = Set(items.map(\.identityKey))
        for item in newItems where seen.insert(item.identityKey).inserted {
            items.append(item)
        }
    }

    /// Dropped on another app or folder.
    func removeAfterDrag(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
    }

    /// Moves what can be moved to the Shelf. A file that no longer resolves stays here.
    func keepOnShelf() {
        let split = FloatingHolderKeepPolicy.split(items) { item in
            if case .file = item.kind { return item.fileURL != nil }
            return true
        }
        ShelfStateViewModel.shared.add(split.moved)
        items = split.stayed
    }

    /// Closing discards the holder's own temporary copies, never the user's files.
    func discard() {
        let shelved = Set(ShelfStateViewModel.shared.items.map(\.identityKey))
        for item in items where !shelved.contains(item.identityKey) {
            item.cleanupStoredData()
        }
        items = []
    }
}

enum FloatingHolderKeepPolicy {
    static func split(_ items: [ShelfItem], canMove: (ShelfItem) -> Bool) -> (moved: [ShelfItem], stayed: [ShelfItem]) {
        var moved: [ShelfItem] = []
        var stayed: [ShelfItem] = []
        for item in items {
            if canMove(item) { moved.append(item) } else { stayed.append(item) }
        }
        return (moved, stayed)
    }
}

/// Where holders go and how big they are.
enum FloatingHolderLayout {
    static let maximumHolders = 6
    /// The Keep / Share / Convert row under the files.
    static let actionBarHeight: CGFloat = 38
    /// Offset for a new holder that would cover an open one.
    static let cascadeStep: CGFloat = 28

    static func size(itemCount: Int) -> CGSize {
        guard itemCount > 0 else { return FloatingDropTargetPlacement.panelSize }
        let preview = FloatingDropTargetPlacement.previewSize(itemCount: itemCount)
        return CGSize(width: preview.width, height: preview.height + actionBarHeight)
    }

    /// Beside the pointer like the single target was, moved along a diagonal
    /// until it no longer sits mostly on top of an open holder.
    static func frame(cursor: CGPoint, screenFrame: CGRect, avoiding others: [CGRect]) -> CGRect {
        var frame = FloatingDropTargetPlacement.frame(cursor: cursor, screenFrame: screenFrame)
        for step in 1...maximumHolders {
            guard others.contains(where: { coversMuch($0, frame) }) else { return frame }
            let shifted = CGPoint(x: cursor.x + CGFloat(step) * cascadeStep, y: cursor.y - CGFloat(step) * cascadeStep)
            frame = FloatingDropTargetPlacement.frame(cursor: shifted, screenFrame: screenFrame)
        }
        return frame
    }

    private static func coversMuch(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = a.intersection(b)
        guard !overlap.isNull else { return false }
        return overlap.width * overlap.height > 0.5 * min(a.width * a.height, b.width * b.height)
    }
}
