//
//  MenuBarCollisionDetector.swift
//  boringNotch
//
//  Detects menu bar status items and app menus that would overlap
//  the closed Now Playing pill so it can be hidden or made transparent.
//

import AppKit
import ApplicationServices
import Combine
import Defaults

@MainActor
final class MenuBarCollisionDetector: ObservableObject {
    static let shared = MenuBarCollisionDetector()

    /// Maps each screen's display UUID to whether a menu bar item currently collides
    /// with the expanded Now Playing pill on that screen.
    @Published private(set) var collidingScreens: [String: Bool] = [:]

    /// Displays without a notch on which the idle notch lies over a menu bar item.
    @Published private(set) var idleCoveringScreens: Set<String> = []

    private var pollingTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var workspaceObservers: [NSObjectProtocol] = []

    private let collisionHorizontalMargin: CGFloat = 4.0
    private let pollInterval: Duration = .milliseconds(1200)

    private init() {
        setupObservers()
        updateMonitoringState()
    }

    deinit {
        pollingTask?.cancel()
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setupObservers() {
        Defaults.publisher(.menuBarCollisionBehavior)
            .map(\.newValue)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateMonitoringState()
            }
            .store(in: &cancellables)

        Defaults.publisher(.shrinkIdleNotchOverMenuBar)
            .map(\.newValue)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateMonitoringState()
            }
            .store(in: &cancellables)

        MusicManager.shared.$isPlaying
            .combineLatest(MusicManager.shared.$isPlayerIdle)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updateMonitoringState()
            }
            .store(in: &cancellables)

        BoringViewCoordinator.shared.$expandingView
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshCollisions()
            }
            .store(in: &cancellables)

        let appActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshCollisions()
            }
        }
        workspaceObservers.append(appActivateObserver)

        let screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // With the idle notch option on, a display without a notch may have come or
                // gone, which decides whether to poll at all.
                if Defaults[.shrinkIdleNotchOverMenuBar] {
                    self?.updateMonitoringState()
                } else {
                    self?.refreshCollisions()
                }
            }
        }
        workspaceObservers.append(screenObserver)
    }

    private func updateMonitoringState() {
        let isEnabled = Defaults[.menuBarCollisionBehavior] != .off
        let watchesIdleNotch = Defaults[.shrinkIdleNotchOverMenuBar]
            && NSScreen.screens.contains { $0.safeAreaInsets.top <= 0 }
        let isMusicActive = MusicManager.shared.isPlaying || !MusicManager.shared.isPlayerIdle

        guard (isEnabled && isMusicActive) || watchesIdleNotch else {
            pollingTask?.cancel()
            pollingTask = nil
            if !collidingScreens.isEmpty {
                collidingScreens = [:]
            }
            if !idleCoveringScreens.isEmpty {
                idleCoveringScreens = []
            }
            return
        }

        refreshCollisions()

        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.pollInterval ?? .milliseconds(1200))
                guard !Task.isCancelled else { break }
                self?.refreshCollisions()
            }
        }
    }

    func refreshCollisions() {
        let watchesPill = Defaults[.menuBarCollisionBehavior] != .off
        let watchesIdleNotch = Defaults[.shrinkIdleNotchOverMenuBar]
        guard watchesPill || watchesIdleNotch else {
            if !collidingScreens.isEmpty {
                collidingScreens = [:]
            }
            if !idleCoveringScreens.isEmpty {
                idleCoveringScreens = []
            }
            return
        }

        let screens = NSScreen.screens
        guard let primaryScreenHeight = screens.first?.frame.height else {
            collidingScreens = [:]
            return
        }

        let statusItemBounds = fetchStatusItemBounds()
        let appMenuBounds = fetchFrontmostAppMenuBounds()
        let allMenuItemBounds = statusItemBounds + appMenuBounds

        var updated: [String: Bool] = [:]
        var idleCovering: Set<String> = []
        for screen in screens {
            guard let uuid = screen.displayUUID else { continue }
            if watchesPill {
                updated[uuid] = hasCollision(
                    on: screen,
                    primaryScreenHeight: primaryScreenHeight,
                    menuItemBounds: allMenuItemBounds
                )
            }
            if watchesIdleNotch, screen.safeAreaInsets.top <= 0,
               Self.items(
                   allMenuItemBounds,
                   overlap: Self.idleNotchSpan(
                       midX: screen.frame.midX,
                       closedWidth: getClosedNotchSize(screenUUID: uuid).width),
                   in: Self.menuBarRow(of: screen, primaryScreenHeight: primaryScreenHeight)) {
                idleCovering.insert(uuid)
            }
        }
        if idleCovering != idleCoveringScreens {
            idleCoveringScreens = idleCovering
        }

        if updated != collidingScreens {
            collidingScreens = updated
        }
    }

    private func hasCollision(
        on screen: NSScreen,
        primaryScreenHeight: CGFloat,
        menuItemBounds: [CGRect]
    ) -> Bool {
        let pillSpan = expectedNowPlayingPillHorizontalSpan(on: screen)
        return Self.items(
            menuItemBounds,
            overlap: (pillSpan.minX - collisionHorizontalMargin)...(pillSpan.maxX + collisionHorizontalMargin),
            in: Self.menuBarRow(of: screen, primaryScreenHeight: primaryScreenHeight))
    }

    /// The menu bar's row on `screen` in Quartz global coordinates (top-left origin), which
    /// AppKit's (bottom-left origin) are converted to.
    private static func menuBarRow(of screen: NSScreen, primaryScreenHeight: CGFloat) -> CGRect {
        let height = max(
            screen.frame.maxY - screen.visibleFrame.maxY,
            screen.safeAreaInsets.top,
            24
        )
        return CGRect(
            x: screen.frame.minX,
            y: primaryScreenHeight - screen.frame.maxY,
            width: screen.frame.width,
            height: height)
    }

    /// Whether any of the items in the menu bar row `bar` reaches into `span`.
    nonisolated static func items(_ items: [CGRect], overlap span: ClosedRange<CGFloat>, in bar: CGRect) -> Bool {
        items.contains { rect in
            rect.maxY > bar.minY && rect.minY < bar.maxY
                && rect.maxX > bar.minX && rect.minX < bar.maxX
                && rect.maxX > span.lowerBound && rect.minX < span.upperBound
        }
    }

    /// What the idle notch covers on a display without a notch, as `ContentView` draws it:
    /// a blank 20 points narrower than the closed width, with the closed padding either side.
    static func idleNotchSpan(midX: CGFloat, closedWidth: CGFloat) -> ClosedRange<CGFloat> {
        let half = (closedWidth - 20 + 2 * cornerRadiusInsets.closed.bottom) / 2
        return (midX - half)...(midX + half)
    }

    private func expectedNowPlayingPillHorizontalSpan(on screen: NSScreen) -> (minX: CGFloat, maxX: CGFloat) {
        let closedSize = getClosedNotchSize(screenUUID: screen.displayUUID)
        let sideIconWidth = max(0, closedSize.height - 12)
        let isInlineExpanding =
            BoringViewCoordinator.shared.expandingView.show
            && BoringViewCoordinator.shared.expandingView.type == .music
            && effectiveSneakPeekStyle(
                Defaults[.sneakPeekStyles],
                hasNotch: screen.safeAreaInsets.top > 0,
                keptInMenuBar: Defaults[.sneakPeekInMenuBarWithoutNotch]) == .inline

        let centerWidth: CGFloat = isInlineExpanding
            ? 380
            : (closedSize.width - cornerRadiusInsets.closed.top)

        // Account for left/right wings, HStack spacing (~16), and closed horizontal padding.
        let totalWidth = centerWidth
            + (2 * sideIconWidth)
            + 16
            + (2 * cornerRadiusInsets.closed.bottom)

        let centerX = screen.frame.midX
        return (minX: centerX - totalWidth / 2, maxX: centerX + totalWidth / 2)
    }

    /// Queries visible menu bar status items via CGWindowListCopyWindowInfo (no Accessibility permission required).
    private func fetchStatusItemBounds() -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowInfoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let statusWindowLayer = Int(CGWindowLevelForKey(.statusWindow))

        var rects: [CGRect] = []
        rects.reserveCapacity(16)

        for info in windowInfoList {
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  layer == statusWindowLayer else {
                continue
            }

            if let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
               ownerPID == currentPID {
                continue
            }

            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width > 1,
                  bounds.height > 1,
                  bounds.width < 600,
                  bounds.height <= 60 else {
                continue
            }

            rects.append(bounds)
        }

        return rects
    }

    /// Queries frontmost app menu bar items via Accessibility when authorized.
    private func fetchFrontmostAppMenuBounds() -> [CGRect] {
        guard AXIsProcessTrusted(),
              let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return []
        }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBar = menuBarRef else {
            return []
        }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return []
        }

        var rects: [CGRect] = []
        rects.reserveCapacity(children.count)

        for child in children {
            var posRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &posRef) == .success,
                  AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeRef) == .success,
                  let posAX = posRef,
                  let sizeAX = sizeRef else {
                continue
            }

            var origin = CGPoint.zero
            var size = CGSize.zero
            if AXValueGetValue(posAX as! AXValue, .cgPoint, &origin),
               AXValueGetValue(sizeAX as! AXValue, .cgSize, &size),
               size.width > 1,
               size.height > 1 {
                rects.append(CGRect(origin: origin, size: size))
            }
        }

        return rects
    }
}
