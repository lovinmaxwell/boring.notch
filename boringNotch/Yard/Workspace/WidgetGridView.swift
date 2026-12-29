//
//  WidgetGridView.swift
//  Notchyard
//
//  The Widgets workspace: a grid of small widgets, edited in place (right-click the notch,
//  then Edit Widgets): remove with the minus badge, add from the plus tile, drag to reorder.
//

import Defaults
import SwiftUI

@MainActor
final class WidgetGridModel: ObservableObject {
    static let shared = WidgetGridModel()
    @Published var isEditing = false

    var layout: [NotchWidgetKind] {
        get { NotchWidgetLayout.resolve(Defaults[.widgetGridLayout]) }
        set { Defaults[.widgetGridLayout] = newValue.map(\.rawValue) }
    }

    /// Opens the notch's Widgets workspace in edit mode (from the notch's context menu).
    func beginEditing() {
        Defaults[.showWidgetsTab] = true
        BoringViewCoordinator.shared.selectTab(.widgets)
        isEditing = true
    }
}

struct WidgetGridView: View {
    @ObservedObject private var model = WidgetGridModel.shared
    @Default(.widgetGridLayout) private var stored
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        let layout = NotchWidgetLayout.resolve(stored)
        VStack(spacing: 6) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(layout) { kind in
                        tile(kind)
                    }
                    if model.isEditing, !NotchWidgetLayout.addable(to: layout).isEmpty {
                        addTile(layout: layout)
                    }
                }
                .padding(.top, 8)
                .padding(.horizontal, 6)
            }
            if model.isEditing {
                HStack {
                    Text("Drag to reorder. Click − to remove.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { model.isEditing = false }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            } else if layout.isEmpty {
                Button("Add Widgets") { model.isEditing = true }
                    .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .onDisappear { model.isEditing = false }
    }

    @ViewBuilder
    private func tile(_ kind: NotchWidgetKind) -> some View {
        NotchWidgetTile(kind: kind)
            .frame(height: 64)
            .overlay(alignment: .topLeading) {
                if model.isEditing {
                    Button {
                        withAnimation(.smooth) { model.layout = NotchWidgetLayout.removing(kind, from: model.layout) }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .red)
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.plain)
                    .offset(x: -5, y: -5)
                    .accessibilityLabel(Text("Remove \(kind.title)"))
                }
            }
            .rotationEffect(.degrees(model.isEditing && !reduceMotion ? wiggle(for: kind) : 0))
            .draggable(kind.rawValue) {
                Label(kind.title, systemImage: kind.symbol).padding(6)
            }
            .dropDestination(for: String.self) { items, _ in
                guard model.isEditing, let raw = items.first, let dragged = NotchWidgetKind(rawValue: raw) else { return false }
                withAnimation(.smooth) { model.layout = NotchWidgetLayout.moving(dragged, to: kind, in: model.layout) }
                return true
            }
    }

    private func addTile(layout: [NotchWidgetKind]) -> some View {
        Menu {
            ForEach(NotchWidgetLayout.addable(to: layout)) { kind in
                Button {
                    withAnimation(.smooth) { model.layout = NotchWidgetLayout.adding(kind, to: model.layout) }
                } label: {
                    Label(kind.title, systemImage: kind.symbol)
                }
            }
        } label: {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .overlay { Image(systemName: "plus").foregroundStyle(.secondary) }
                .frame(height: 64)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel("Add widget")
    }

    /// A small fixed tilt per widget, alternating, so the grid reads as editable.
    private func wiggle(for kind: NotchWidgetKind) -> Double {
        (NotchWidgetKind.allCases.firstIndex(of: kind) ?? 0).isMultiple(of: 2) ? 1.2 : -1.2
    }
}
