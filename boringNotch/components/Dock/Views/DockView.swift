//
//  DockView.swift
//  boringNotch
//
//  Created by Nahel-b on 19/03/2026.
//
//  Dock tab (PR 1109): websites the user pinned in Settings, opened in the default browser.
//

import AppKit
import Defaults
import SwiftUI

struct DockView: View {
    @Default(.dockItems) private var dockItems
    @Default(.showDockLabels) private var showDockLabels
    @Default(.dockMaxItemsPerColumn) private var maxItemsPerColumn

    private let spacing: CGFloat = 6

    private var rowsPerColumn: Int { max(1, maxItemsPerColumn) }

    private var columns: [[DockItem]] {
        stride(from: 0, to: dockItems.count, by: rowsPerColumn).map {
            Array(dockItems[$0..<min($0 + rowsPerColumn, dockItems.count)])
        }
    }

    var body: some View {
        if dockItems.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "bookmark")
                    .font(.title2)
                Text("No items in Dock")
                Text("Add websites in Settings › Dock.")
                    .font(.caption)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { proxy in
                let itemSize = itemSize(forHeight: proxy.size.height)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: spacing * 2) {
                        ForEach(columns.indices, id: \.self) { columnIndex in
                            VStack(alignment: .leading, spacing: spacing) {
                                ForEach(columns[columnIndex]) { item in
                                    Button {
                                        NSWorkspace.shared.open(item.url)
                                    } label: {
                                        DockItemCell(item: item, itemSize: itemSize, showDockLabels: showDockLabels)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                    .frame(minHeight: proxy.size.height, alignment: .center)
                }
            }
        }
    }

    private func itemSize(forHeight height: CGFloat) -> CGFloat {
        let totalSpacing = spacing * CGFloat(rowsPerColumn - 1)
        return min(48, max(16, ((height - totalSpacing) / CGFloat(rowsPerColumn)).rounded(.down)))
    }
}
