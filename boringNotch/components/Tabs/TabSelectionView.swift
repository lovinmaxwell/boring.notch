// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  TabSelectionView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    var id: NotchTabSelection { selection }
    let label: String
    let icon: String
    let selection: NotchTabSelection
    var iconImage: NSImage? = nil
}

struct TabSelectionView: View {
    enum Presentation {
        case embedded
        case floating(maximumWidth: CGFloat)
    }

    var presentation: Presentation = .embedded
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var registry = ExtensionTabRegistry.shared
    // Observed so the strip follows the feature toggles behind each tab.
    @Default(.compactMode) private var compactMode
    @Default(.boringShelf) private var shelfEnabled
    @Default(.clipboardHistoryEnabled) private var clipboardEnabled
    @Default(.showTabLabels) private var showTabLabels
    @Default(.showShelfTabBadge) private var showShelfTabBadge
    @ObservedObject private var shelf = ShelfStateViewModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace var animation

    /// Enabled built-in tabs, then installed extension tabs. The music tab is
    /// always present, so this is never empty.
    private var tabs: [TabModel] {
        let extensionTabs = Dictionary(
            registry.tabs(for: coordinator.extensionTabPresentation).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return coordinator.availableTabs.compactMap { selection in
            switch selection {
            case .builtIn(let view):
                return TabModel(label: String(localized: view.localizedTitle), icon: view.tabIcon, selection: selection)
            case .extensionTab(let id):
                guard let tab = extensionTabs[id] else { return nil }
                return TabModel(label: tab.descriptor.title, icon: tab.systemSymbol, selection: selection,
                                iconImage: tab.iconImage)
            }
        }
    }

    var body: some View {
        let tabs = self.tabs
        let selection = coordinator.tabSelection

        Group {
            switch presentation {
            case .embedded:
                measuredStrip(tabs: tabs, selection: selection)
            case .floating(let maximumWidth):
                measuredStrip(tabs: tabs, selection: selection)
                    .frame(width: NotchTabStripMetrics.floatingContentWidth(tabCount: tabs.count, maximumWidth: maximumWidth))
                    .padding(.horizontal, NotchTabStripMetrics.horizontalPadding)
                    .padding(.vertical, NotchTabStripMetrics.verticalPadding)
                    .background(.black, in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Notch tabs")
    }

    private func measuredStrip(tabs: [TabModel], selection: NotchTabSelection) -> some View {
        GeometryReader { geometry in
            tabStrip(tabs: tabs, selection: selection,
                     showsOverflow: CGFloat(tabs.count) * TabButton.width > geometry.size.width)
        }
        .frame(height: NotchTabStripMetrics.buttonHeight)
    }

    private func tabStrip(tabs: [TabModel], selection: NotchTabSelection, showsOverflow: Bool) -> some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(tabs) { tab in
                            TabButton(label: tab.label, icon: tab.icon, selected: selection == tab.selection,
                                      iconImage: tab.iconImage,
                                      showsLabel: showTabLabels && selection == tab.selection,
                                      badge: badge(for: tab.selection)) {
                                select(tab.selection)
                            }
                            .frame(height: NotchTabStripMetrics.buttonHeight)
                            .foregroundStyle(tab.selection == selection ? .white : .gray)
                            .background {
                                if tab.selection == selection {
                                    Capsule()
                                        .fill(Color(nsColor: .secondarySystemFill))
                                        .matchedGeometryEffect(id: "capsule", in: animation)
                                }
                            }
                            .id(tab.id)
                        }
                    }
                }
                .clipShape(Capsule())
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
                .onChange(of: selection) { _, newSelection in
                    withAnimation(reduceMotion ? nil : .smooth) { proxy.scrollTo(newSelection, anchor: .center) }
                }
            }
            if showsOverflow {
                Menu {
                    Picker("Active tab", selection: Binding(get: { coordinator.tabSelection }, set: select)) {
                        ForEach(tabs) { tab in
                            Label {
                                Text(tab.label)
                            } icon: {
                                TabIcon(symbol: tab.icon, image: tab.iconImage)
                            }
                            .tag(tab.selection)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 22, height: NotchTabStripMetrics.buttonHeight)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("All tabs")
                .accessibilityLabel("All tabs")
            }
        }
    }

    private func badge(for tab: NotchTabSelection) -> Int {
        guard showShelfTabBadge, tab == .builtIn(.shelf) else { return 0 }
        return shelf.items.count
    }

    private func select(_ tab: NotchTabSelection) {
        // A menu can outlive a metadata or mode change. Resolve against the
        // current tabs again instead of selecting a stale hidden entry.
        guard coordinator.tabSelection != tab, coordinator.availableTabs.contains(tab) else { return }
        coordinator.selectTab(tab, animation: reduceMotion ? nil : .smooth)
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel(camera: CameraModel()))
}
