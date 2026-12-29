// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  matters.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 05/08/24.
//

import Defaults
import Foundation
import SwiftUI

/// Matches the popovers' dismiss delay; long enough to reach a control
/// inside the panel without closing under the pointer.
let hoverExitDelayMilliseconds: Double = 350
/// Allows SwiftUI's drop callback to record the drop after the global mouse-up monitor fires.
let dropEventAcknowledgementDelayMilliseconds: Double = 500
let shadowPadding: CGFloat = 20
let defaultOpenNotchSize: CGSize = .init(width: 640, height: 190)
/// The calendar and the mirror each need room beside the player, so the open
/// notch can only get narrower than 560 when both are off.
var openNotchWidthRange: ClosedRange<CGFloat> {
    (Defaults[.showCalendar] || Defaults[.showMirror] ? 560 : 480)...820
}
let openNotchHeightRange: ClosedRange<CGFloat> = 180...260
let nonNotchWidthRange: ClosedRange<CGFloat> = 100...260

/// Size of the open notch, as configured in Settings.
var openNotchSize: CGSize {
    .init(
        width: Defaults[.openNotchWidth].clamped(to: openNotchWidthRange),
        height: Defaults[.openNotchHeight].clamped(to: openNotchHeightRange)
    )
}

/// The Agents workspace shows two sessions side by side with their requests and replies.
let agentsOpenNotchHeight: CGFloat = 300
/// The Terminal workspace needs room for a usable number of rows and columns.
let terminalOpenNotchSize: CGSize = .init(width: 680, height: 330)

/// The Apple Intelligence PDF summary (PR 1145) replaces the shelf and needs more height.
let pdfSummaryOpenNotchHeight: CGFloat = 340

/// The stacked-days calendar layout (PR 1528) needs a taller open notch on the calendar tab.
let calendarDayStackHeight: CGFloat = 310

private var usesDayStackCalendar: Bool {
    Defaults[.calendarTabLayout] == .dayStack && NotchViews.calendar.isEnabled
}

/// Open size for a tab: the configured size, taller for the stacked-days calendar, and the
/// notes layout's own size for Apple Notes (PR 1500). The window grows to fit (NotchWindowManager).
/// Extension tabs use the configured size; their content adapts to it.
@MainActor
func notchOpenSize(for selection: NotchTabSelection) -> CGSize {
    switch selection {
    case .builtIn(let view): return notchOpenSize(for: view)
    case .extensionTab: return openNotchSize
    }
}

@MainActor
func notchOpenSize(for view: NotchViews) -> CGSize {
    switch view {
    case .calendar where usesDayStackCalendar:
        return .init(width: openNotchSize.width, height: max(openNotchSize.height, calendarDayStackHeight))
    case .notes:
        return BoringViewCoordinator.shared.notesLayoutState.preferredSize
    case .agents:
        return .init(width: max(openNotchSize.width, 640), height: max(openNotchSize.height, agentsOpenNotchHeight))
    case .shelf where AppleIntelligencePDFSummaryState.shared.isPresented:
        return .init(width: openNotchSize.width, height: max(openNotchSize.height, pdfSummaryOpenNotchHeight))
    case .terminal:
        return .init(width: max(openNotchSize.width, terminalOpenNotchSize.width), height: max(openNotchSize.height, terminalOpenNotchSize.height))
    default:
        return openNotchSize
    }
}

var windowSize: CGSize {
    let tallest = usesDayStackCalendar ? max(openNotchSize.height, calendarDayStackHeight) : openNotchSize.height
    return .init(width: openNotchSize.width, height: tallest + floatingTabStripReservation + shadowPadding)
}

/// The detached tab strip and its hoverable gap stay inside the notch window,
/// so the window reserves room for them only while tabs float below the notch.
var floatingTabStripReservation: CGFloat {
    Defaults[.compactMode] || Defaults[.floatingTabsInStandardMode] ? NotchTabStripMetrics.floatingReservation : 0
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
let cornerRadiusInsets: (opened: (top: CGFloat, bottom: CGFloat), closed: (top: CGFloat, bottom: CGFloat)) = (opened: (top: 19, bottom: 24), closed: (top: 6, bottom: 14))

/// Compact mode uses a much rounder opened shape than the standard layout
/// — matching Atoll's minimalisticCornerRadiusInsets (35/35 against the
/// standard 19/24). At compact's smaller size the standard radius reads
/// square; the rounder corners are what make it look like a pill rather
/// than a shrunken panel.
let compactCornerRadiusInsets: (opened: (top: CGFloat, bottom: CGFloat), closed: (top: CGFloat, bottom: CGFloat)) = (opened: (top: 35, bottom: 35), closed: cornerRadiusInsets.closed)

/// Keep activity content clear of the physical camera bezel.
let liveActivityEdgeMargin: CGFloat = 8

/// Splits the empty space on each side of the closed notch's music live activity.
/// The lower bound keeps the content clear of the rounded corners and the hardware bezel.
struct MusicLiveActivityMargin {
    static let range: ClosedRange<CGFloat> = 10...30

    let total: CGFloat
    /// Between the content (album art / waveform) and the outer edge of the notch.
    var outer: CGFloat { total / 2 + 3 }
    /// Between the content and the physical notch edge.
    var inner: CGFloat { total / 2 - 3 }

    init(_ total: CGFloat) {
        self.total = min(max(total, Self.range.lowerBound), Self.range.upperBound)
    }
}

enum MusicPlayerImageSizes {
    static let cornerRadiusInset: (opened: CGFloat, closed: CGFloat) = (opened: 13.0, closed: 4.0)
    static let size = (opened: CGSize(width: 90, height: 90), closed: CGSize(width: 20, height: 20))
}

@MainActor func getScreenFrame(_ screenUUID: String? = nil) -> CGRect? {
    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }

    if let screen = selectedScreen {
        return screen.frame
    }

    return nil
}

/// How far the hardware notch hangs below `safeAreaInsets.top`. The inset is the
/// content-safe line, which sits 1 pt above the notch's lower edge (32 pt inset vs. a
/// 33 pt notch on a 14" M1 Pro, a 13" M2 Air and an M5 Air at 1470x956). Drawing
/// exactly the inset leaves a sliver of the physical notch visible below the closed
/// notch; 2 pt is already visibly taller than the notch on device.
private let physicalNotchOverhang: CGFloat = 1

/// Height of the physical notch on `screen`, or nil when it has none. Derived from
/// the screen's own safe area rather than the menu bar, whose height depends on the
/// macOS version and collapses when it auto-hides. Rounded up to whole backing
/// pixels so the bottom edge never lands mid-pixel above the notch.
@MainActor func physicalNotchHeight(of screen: NSScreen) -> CGFloat? {
    let safeAreaTop = screen.safeAreaInsets.top
    guard safeAreaTop > 0 else { return nil }
    let scale = max(screen.backingScaleFactor, 1)
    return ((safeAreaTop + physicalNotchOverhang) * scale).rounded(.up) / scale
}

/// Height of the closed, idle notch on a display without a hardware notch: a thin strip
/// unless the user asked for the height chosen in Sizing.
func idleNonNotchHeight(closedHeight: CGFloat, usesFullHeight: Bool) -> CGFloat {
    usesFullHeight ? closedHeight : 11
}

/// What is left of an idle notch that steps aside for menu bar items: a strip along the top
/// edge of the screen, above where the items are clicked, that still takes the pointer.
let yieldedIdleNotchHeight: CGFloat = 4

/// The sneak peek style for one display. The standard style draws under the closed notch, which
/// on a display without a notch is below its menu bar, over whatever window is there.
func effectiveSneakPeekStyle(_ chosen: SneakPeekStyle, hasNotch: Bool, keptInMenuBar: Bool) -> SneakPeekStyle {
    !hasNotch && keptInMenuBar ? .inline : chosen
}

/// Volume, brightness and the other indicators have the same two places as the music peek.
func effectiveInlineOSD(_ chosen: Bool, hasNotch: Bool, keptInMenuBar: Bool) -> Bool {
    chosen || (!hasNotch && keptInMenuBar)
}

/// The styles the connected displays call for, for what is announced to all of them at once.
@MainActor func connectedSneakPeekStyles() -> Set<SneakPeekStyle> {
    let styles = Set(NSScreen.screens.map { screen in
        effectiveSneakPeekStyle(
            Defaults[.sneakPeekStyles],
            hasNotch: screen.safeAreaInsets.top > 0,
            keptInMenuBar: Defaults[.sneakPeekInMenuBarWithoutNotch])
    })
    // With no screen attached for the moment, announce the chosen style as usual.
    return styles.isEmpty ? [Defaults[.sneakPeekStyles]] : styles
}

@MainActor func getRealNotchHeight() -> CGFloat {
    for screen in NSScreen.screens {
        if let height = physicalNotchHeight(of: screen) {
            return height
        }
    }

    return 38
}

@MainActor private func defaultMenuBarHeight(hasNotch: Bool) -> CGFloat {
    if #available(macOS 26.0, *) {
        return hasNotch ? 38 : 29
    }

    return hasNotch ? 43 : 23
}

@MainActor private func resolvedMenuBarHeight(for screen: NSScreen?) -> CGFloat {
    if let screen {
        let measuredHeight = max(0, screen.frame.maxY - screen.visibleFrame.maxY - 1)
        if measuredHeight > 0 {
            // On a notch display the measured bar can come out at the safe-area inset,
            // which is shorter than the hardware notch; never draw less than the notch.
            return max(measuredHeight, physicalNotchHeight(of: screen) ?? 0)
        }

        return max(defaultMenuBarHeight(hasNotch: screen.safeAreaInsets.top > 0), physicalNotchHeight(of: screen) ?? 0)
    }

    return defaultMenuBarHeight(hasNotch: false)
}

@MainActor func getMenuBarHeight(for screen: NSScreen?) -> CGFloat {
    resolvedMenuBarHeight(for: screen ?? NSScreen.main ?? NSScreen.screens.first)
}

@MainActor func getMenuBarHeight(hasNotch: Bool) -> CGFloat {
    if let matchingScreen = NSScreen.screens.first(where: { ($0.safeAreaInsets.top > 0) == hasNotch }) {
        return resolvedMenuBarHeight(for: matchingScreen)
    }

    return defaultMenuBarHeight(hasNotch: hasNotch)
}

/// Normalizes custom non-notch heights saved by versions that allowed 1...14 pt.
/// Zero remains a supported setting; the current slider jumps from 0 directly to 15.
enum LegacyNonNotchHeightMigration {
    static func migratedHeight(_ height: CGFloat) -> CGFloat {
        guard height > 0, height < 15 else { return height }
        return 15
    }

    @MainActor
    static func applyIfNeeded() {
        let currentHeight = Defaults[.nonNotchHeight]
        let newHeight = migratedHeight(currentHeight)
        guard newHeight != currentHeight else { return }
        Defaults[.nonNotchHeight] = newHeight
    }
}

@MainActor func syncNotchHeightIfNeeded() {
    var didChangeHeight = false

    // "Match real notch height" isn't a valid choice for a non-notch display
    // — there's no real notch to match — so it's not offered in that
    // Picker. A value here can only be leftover from an older build that
    // allowed it; fall back to the sensible default rather than leaving a
    // persisted value with no matching Picker tag.
    if Defaults[.nonNotchHeightMode] == .matchRealNotchSize {
        Defaults[.nonNotchHeightMode] = .matchMenuBar
    }

    switch Defaults[.notchHeightMode] {
    case .matchRealNotchSize:
        let realHeight = getRealNotchHeight()
        if Defaults[.notchHeight] != realHeight {
            Defaults[.notchHeight] = realHeight
            didChangeHeight = true
        }

    case .matchMenuBar:
        let menuHeight = getMenuBarHeight(hasNotch: true)
        if Defaults[.notchHeight] != menuHeight {
            Defaults[.notchHeight] = menuHeight
            didChangeHeight = true
        }

    case .custom:
        break
    }

    switch Defaults[.nonNotchHeightMode] {
    case .matchMenuBar:
        let menuHeight = getMenuBarHeight(hasNotch: false)
        if Defaults[.nonNotchHeight] != menuHeight {
            Defaults[.nonNotchHeight] = menuHeight
            didChangeHeight = true
        }

    case .matchRealNotchSize, .custom:
        break
    }

    if didChangeHeight {
        NotificationCenter.default.post(name: .notchHeightChanged, object: nil)
    }
}

@MainActor func getClosedNotchSize(screenUUID: String? = nil) -> CGSize {
    // Default notch size, to avoid using optionals
    var notchHeight: CGFloat = Defaults[.nonNotchHeight]
    var notchWidth: CGFloat = Defaults[.nonNotchWidth].clamped(to: nonNotchWidthRange)

    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }

    // Check if the screen is available
    if let screen = selectedScreen {
        // Calculate and set the exact width of the notch
        if let topLeftNotchpadding: CGFloat = screen.auxiliaryTopLeftArea?.width,
           let topRightNotchpadding: CGFloat = screen.auxiliaryTopRightArea?.width {
            notchWidth = screen.frame.width - topLeftNotchpadding - topRightNotchpadding + 4
        }
        notchHeight = screen.safeAreaInsets.top > 0 ? Defaults[.notchHeight] : Defaults[.nonNotchHeight]
    }

    return .init(width: notchWidth, height: notchHeight)
}
