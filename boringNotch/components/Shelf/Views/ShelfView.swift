// Copyright (c) 2026 Harsh Vardhan Goswami (@theboringhumane).
// Attribution applies to the extension platform contributions.

//
//  ShelfView.swift
//  boringNotch
//
//  Created by Alexander on 2025-09-24.
//

import Defaults
import SwiftUI

struct ShelfView: View {
    let dropInteraction: DropInteractionState
    let animation: Animation?
    /// Compact workspaces shrink the share target and the well's padding.
    var compact: Bool = false
    @Default(.appleIntelligencePDFSummary) private var appleIntelligencePDFSummary
    @Default(.shelfConvertTarget) private var shelfConvertTarget
    @Default(.videoDownloadsEnabled) private var videoDownloadsEnabled
    @ObservedObject private var videoTools = VideoToolsManager.shared

    private var showsVideoTile: Bool { videoDownloadsEnabled && videoTools.isInstalled }

    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            if compact {
                FileShareView(dropInteraction: dropInteraction, compact: true)
                    .frame(width: 72)
                if shelfConvertTarget {
                    ConvertDropView(dropInteraction: dropInteraction, compact: true)
                        .frame(width: 72)
                }
                if showsVideoTile {
                    VideoLinkTile(compact: true)
                        .frame(width: 72)
                }
            } else {
                FileShareView(dropInteraction: dropInteraction)
                    .aspectRatio(1, contentMode: .fit)
                if shelfConvertTarget {
                    ConvertDropView(dropInteraction: dropInteraction)
                        .aspectRatio(1, contentMode: .fit)
                }
                if showsVideoTile {
                    VideoLinkTile()
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            if appleIntelligencePDFSummary && PDFAppleIntelligenceSummaryService.isSupportedOS {
                AppleIntelligencePDFDropView(dropInteraction: dropInteraction)
                    .aspectRatio(1, contentMode: .fit)
            }
            ShelfDropWell(
                dropInteraction: dropInteraction,
                animation: animation,
                compact: compact
            )
        }
    }
}
