//
//  DockItemCell.swift
//  boringNotch
//
//  Created by Nahel-b on 19/03/2026.
//

import SwiftUI

struct DockItemCell: View {
    let item: DockItem
    let itemSize: CGFloat
    let showDockLabels: Bool

    @State private var isHover = false

    var body: some View {
        HStack(spacing: 6) {
            DockFaviconImage(url: item.imageURL, size: itemSize)
                .scaleEffect(isHover ? 1.15 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHover)
            if showDockLabels {
                Text(item.name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHover = $0 }
        .help(item.name.isEmpty ? item.url.absoluteString : item.name)
    }
}
