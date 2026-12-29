//
//  DragDetector.swift
//  boringNotch
//
//  Created by Alexander on 2025-11-20.
//

import Cocoa
import Defaults
import UniformTypeIdentifiers

final class DragDetector {
    // MARK: - Callbacks

    typealias VoidCallback = () -> Void
    typealias PositionCallback = (_ globalPoint: CGPoint) -> Void

    var onDragEntersNotchRegion: VoidCallback?
    var onDragExitsNotchRegion: VoidCallback?
    var onDragMove: PositionCallback?

    private var mouseDownMonitor: Any?
    private var mouseDraggedMonitor: Any?
    private var mouseUpMonitor: Any?

    private var pasteboardChangeCount: Int = -1
    private var evaluatedChangeCount: Int = -1
    private var isDragging: Bool = false
    private var isContentDragging: Bool = false
    private var hasEnteredNotchRegion: Bool = false

    private var dragStartLocation: CGPoint = .zero

    private let notchRegion: CGRect
    private let screenFrame: CGRect
    private let dragPasteboard = NSPasteboard(name: .drag)

    init(notchRegion: CGRect, screenFrame: CGRect) {
        self.notchRegion = notchRegion
        self.screenFrame = screenFrame
    }

    /// Whether a drag may trigger the expanded detection region.
    ///
    /// Links and text picked up level with the region are usually bookmarks or tabs being
    /// rearranged in a browser toolbar, so they must reach the closed notch itself instead.
    /// File drags are always allowed.
    func canTriggerNotchRegion(dragStart: CGPoint, containsFiles: Bool) -> Bool {
        guard !containsFiles else { return true }

        let startedOnScreen = dragStart.x >= screenFrame.minX && dragStart.x < screenFrame.maxX
        let startedLevelWithRegion = dragStart.y >= notchRegion.minY && dragStart.y <= notchRegion.maxY
        return !(startedOnScreen && startedLevelWithRegion)
    }

    // MARK: - Private Helpers

    /// Checks if the drag pasteboard contains valid content types that can be dropped on the shelf
    private func hasValidDragContent() -> Bool {
        guard let items = dragPasteboard.pasteboardItems, !items.isEmpty else { return false }

        let validTypes: [NSPasteboard.PasteboardType] = [
            .fileURL,
            NSPasteboard.PasteboardType(UTType.url.identifier),
            .string
        ]
        return items.allSatisfy { item in
            // An item can advertise auxiliary formats alongside its supported content.
            item.types.contains { validTypes.contains($0) }
        }
    }

    private func dragContainsFiles() -> Bool {
        dragPasteboard.pasteboardItems?.contains { $0.types.contains(.fileURL) } ?? false
    }

    func startMonitoring() {
        stopMonitoring()

        // Track pasteboard to detect content drag
        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            guard let self = self else { return }
            self.pasteboardChangeCount = self.dragPasteboard.changeCount
            self.dragStartLocation = NSEvent.mouseLocation
            self.evaluatedChangeCount = -1
            self.isDragging = true
            self.isContentDragging = false
            self.hasEnteredNotchRegion = false
        }

        // Track drag movement and notch region intersection
        mouseDraggedMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            guard let self = self else { return }
            guard self.isDragging, Defaults[.boringShelf] else { return }

            let changeCount = self.dragPasteboard.changeCount
            // Inspect the pasteboard once per change count; later events of the
            // same drag reuse the verdict instead of hitting the pasteboard server.
            if changeCount != self.pasteboardChangeCount, changeCount != self.evaluatedChangeCount {
                self.evaluatedChangeCount = changeCount
                self.isContentDragging = self.hasValidDragContent()
                    && self.canTriggerNotchRegion(
                        dragStart: self.dragStartLocation,
                        containsFiles: self.dragContainsFiles()
                    )
            }

            // Only process position when content is being dragged
            if self.isContentDragging {
                let mouseLocation = NSEvent.mouseLocation
                self.onDragMove?(mouseLocation)

                // Track notch region entry/exit
                let containsMouse = self.notchRegion.contains(mouseLocation)
                if containsMouse && !self.hasEnteredNotchRegion {
                    self.hasEnteredNotchRegion = true
                    self.onDragEntersNotchRegion?()
                } else if !containsMouse && self.hasEnteredNotchRegion {
                    self.hasEnteredNotchRegion = false
                    self.onDragExitsNotchRegion?()
                }
            }
        }

        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            guard let self = self else { return }
            guard self.isDragging else { return }

            self.isDragging = false
            self.isContentDragging = false
            self.hasEnteredNotchRegion = false
            self.pasteboardChangeCount = -1
            self.evaluatedChangeCount = -1
        }
    }

    func stopMonitoring() {
        [mouseDownMonitor, mouseDraggedMonitor, mouseUpMonitor].forEach { monitor in
            if let monitor = monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
        mouseDownMonitor = nil
        mouseDraggedMonitor = nil
        mouseUpMonitor = nil
        isDragging = false
        isContentDragging = false
        hasEnteredNotchRegion = false
    }

    deinit {
        stopMonitoring()
    }
}

/// One global watch for a file, link, or text drag, used by the floating drop target (PR 1634).
/// The notch's per-screen DragDetector above keeps its own monitors and region filtering.
final class DragSession {
    static let shared = DragSession()

    private struct Subscriber {
        var onMove: (CGPoint) -> Void
        var onEnd: () -> Void
    }

    private var subscribers: [UUID: Subscriber] = [:]
    private var mouseDownMonitor: Any?
    private var mouseDraggedMonitor: Any?
    private var mouseUpMonitor: Any?

    private var pasteboardChangeCount = -1
    private var isDragging = false
    /// A file, link, or text drag from another app is under way. Drags that start in this app
    /// send it no global events, so they never set this.
    private(set) var isContentDragging = false
    private let dragPasteboard = NSPasteboard(name: .drag)

    private init() {}

    /// Moves arrive only after the drag pasteboard holds droppable content. `onEnd` arrives
    /// on mouse-up for that content drag, not for a click that never picked anything up.
    @discardableResult
    func subscribe(onMove: @escaping (CGPoint) -> Void, onEnd: @escaping () -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = Subscriber(onMove: onMove, onEnd: onEnd)
        if subscribers.count == 1 {
            installMonitors()
        }
        return id
    }

    func unsubscribe(_ id: UUID) {
        guard subscribers.removeValue(forKey: id) != nil else { return }
        if subscribers.isEmpty {
            removeMonitors()
        }
    }

    private func installMonitors() {
        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            guard let self else { return }
            self.pasteboardChangeCount = self.dragPasteboard.changeCount
            self.isDragging = true
            self.isContentDragging = false
        }

        mouseDraggedMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            guard let self, self.isDragging else { return }
            self.noteContentDragIfNeeded()
            guard self.isContentDragging else { return }
            let point = NSEvent.mouseLocation
            let subscribers = Array(self.subscribers.values)
            for subscriber in subscribers {
                subscriber.onMove(point)
            }
        }

        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            guard let self, self.isDragging else { return }
            let endedContentDrag = self.isContentDragging
            self.isDragging = false
            self.isContentDragging = false
            self.pasteboardChangeCount = -1
            // A plain click never became a content drag. Notifying subscribers would
            // look like the drag that opened the floating target had ended.
            guard endedContentDrag else { return }
            let subscribers = Array(self.subscribers.values)
            for subscriber in subscribers {
                subscriber.onEnd()
            }
        }
    }

    private func noteContentDragIfNeeded() {
        let pasteboardChanged = dragPasteboard.changeCount != pasteboardChangeCount
        guard pasteboardChanged, !isContentDragging, ShelfDropService.canAccept(dragPasteboard) else { return }
        isContentDragging = true
    }

    private func removeMonitors() {
        for monitor in [mouseDownMonitor, mouseDraggedMonitor, mouseUpMonitor] {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
        mouseDownMonitor = nil
        mouseDraggedMonitor = nil
        mouseUpMonitor = nil
        isDragging = false
        isContentDragging = false
        pasteboardChangeCount = -1
    }
}
