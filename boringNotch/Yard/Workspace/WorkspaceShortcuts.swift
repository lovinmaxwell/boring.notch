//
//  WorkspaceShortcuts.swift
//  Notchyard
//
//  A global shortcut per workspace: opens the notch under the pointer on that workspace,
//  or closes it when it already shows it. None has a default; the user records them.
//

import Defaults
import KeyboardShortcuts
import SwiftUI

extension NotchViews {
    /// Workspaces that can have an "open" shortcut (every real tab).
    static var shortcutWorkspaces: [NotchViews] { allCases.filter { $0 != .dailyPlanning } }

    var openShortcutName: KeyboardShortcuts.Name {
        KeyboardShortcuts.Name("openWorkspace_\(rawValue)")
    }
}

extension AppDelegate {
    func registerWorkspaceShortcuts() {
        for workspace in NotchViews.shortcutWorkspaces {
            KeyboardShortcuts.onKeyDown(for: workspace.openShortcutName) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.toggleWorkspace(workspace)
                }
            }
        }
    }

    /// Opens `workspace` on the notch under the pointer, or closes the notch if it is
    /// already open there. A workspace whose feature is off does nothing.
    @MainActor
    func toggleWorkspace(_ workspace: NotchViews) {
        guard workspace.isEnabled else { return }
        let viewModel = viewModelUnderPointer()
        closeNotchTask?.cancel()
        closeNotchTask = nil
        if viewModel.notchState == .open, coordinator.tabSelection == .builtIn(workspace) {
            viewModel.close()
        } else {
            _ = viewModel.open()
            coordinator.currentView = workspace
        }
    }

    @MainActor
    func viewModelUnderPointer() -> BoringViewModel {
        let mouse = NSEvent.mouseLocation
        guard Defaults[.displayMode].isPerDisplay else { return vm }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
           let uuid = screen.displayUUID,
           let model = viewModels[uuid] {
            return model
        }
        // The pointer is on a display without a notch: use the main display's, or any.
        return NSScreen.main?.displayUUID.flatMap { viewModels[$0] }
            ?? viewModels.values.first
            ?? vm
    }
}

/// Recorders for the per-workspace shortcuts, shown in Settings > Shortcuts.
struct WorkspaceShortcutsSection: View {
    var body: some View {
        Section {
            ForEach(NotchViews.shortcutWorkspaces) { workspace in
                KeyboardShortcuts.Recorder(
                    String(localized: "Open \(String(localized: workspace.localizedTitle)):"),
                    name: workspace.openShortcutName
                )
            }
        } header: {
            Text("Workspaces")
        } footer: {
            Text("Each shortcut opens the notch on that workspace, or closes it when it is already open there.")
                .foregroundStyle(.secondary)
                .font(.caption)
        }
    }
}
