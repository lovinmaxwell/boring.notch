// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

/// What the open notch shows: a built-in tab (`NotchViews`, persisted by its
/// raw value) or a tab contributed by an installed extension. Extension tabs
/// live outside `NotchViews` so built-in preferences keep their stored form.
enum NotchTabSelection: Hashable {
    case builtIn(NotchViews)
    case extensionTab(ExtensionTabID)

    /// Registration never steals selection. Removing or disabling the selected
    /// extension returns to `fallback` while built-in selections stay untouched.
    func reconciled(availableExtensionTabs: Set<ExtensionTabID>, fallback: NotchViews = .music) -> Self {
        if case .extensionTab(let id) = self, !availableExtensionTabs.contains(id) {
            return .builtIn(fallback)
        }
        return self
    }
}
