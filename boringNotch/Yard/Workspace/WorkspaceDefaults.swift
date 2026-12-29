//
//  WorkspaceDefaults.swift
//  Notchyard
//
//  Settings for the workspace switcher and the widget grid.
//

import Defaults
import Foundation

extension Defaults.Keys {
    /// Show the name of the selected workspace next to its icon in the switcher.
    static let showTabLabels = Key<Bool>("showTabLabels", default: false)
    /// Show how many files the Shelf holds on its switcher icon.
    static let showShelfTabBadge = Key<Bool>("showShelfTabBadge", default: true)
    /// Hide the switcher; workspaces stay reachable from shortcuts and swipes.
    static let hideTabStrip = Key<Bool>("hideTabStrip", default: false)

    /// The Widgets workspace (a grid of small widgets). Off by default.
    static let showWidgetsTab = Key<Bool>("showWidgetsTab", default: false)
    /// Widgets on the grid, in order.
    static let widgetGridLayout = Key<[String]>("widgetGridLayout", default: NotchWidgetKind.defaultLayout.map(\.rawValue))
}
