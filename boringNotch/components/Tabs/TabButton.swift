// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  TabButton.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-24.
//

import SwiftUI

struct TabButton: View {
    static let width = NotchTabStripMetrics.buttonWidth
    let label: String
    let icon: String
    let selected: Bool
    var iconImage: NSImage? = nil
    /// Show the label beside the icon (the selected workspace, when labels are on).
    var showsLabel = false
    /// A count drawn on the icon's corner (files on the Shelf); hidden at 0.
    var badge = 0
    let onClick: () -> Void

    var body: some View {
        Button(action: onClick) {
            HStack(spacing: badge > 0 ? 10 : 5) {
                TabIcon(symbol: icon, image: iconImage)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text(badge > 99 ? "99+" : "\(badge)")
                                .font(.system(size: 8, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(.black)
                                .padding(.horizontal, 3)
                                .frame(minWidth: 12, minHeight: 12)
                                .background(.white, in: Capsule())
                                .offset(x: 8, y: -6)
                                .accessibilityHidden(true)
                        }
                    }
                if showsLabel {
                    Text(label)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, showsLabel ? 10 : 0)
            .frame(minWidth: Self.width, minHeight: NotchTabStripMetrics.buttonHeight)
            .contentShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(badge > 0 ? Text("^[\(badge) item](inflect: true)") : Text(""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The same bounded glyph is used in the strip and its native overflow menu.
struct TabIcon: View {
    let symbol: String
    var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: symbol)
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    TabButton(label: "Home", icon: "tray.fill", selected: true) {
        Log.general.debug("Tapped")
    }
}
