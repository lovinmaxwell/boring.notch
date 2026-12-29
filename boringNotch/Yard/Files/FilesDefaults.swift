//
//  FilesDefaults.swift
//  Notchyard
//
//  Settings for file conversion, floating holders and the downloads activity.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Defaults
import Foundation

extension Defaults.Keys {
    /// Show the Convert target beside the share target on the Shelf.
    static let shelfConvertTarget = Key<Bool>("shelfConvertTarget", default: true)
    /// Show browser downloads from the Downloads folder on the notch. Reads that folder, so off by default.
    static let downloadsActivity = Key<Bool>("downloadsActivity", default: false)
    /// Offer to download the video behind a copied link. Installs and runs yt-dlp and ffmpeg
    /// through the helper, so off by default.
    static let videoDownloadsEnabled = Key<Bool>("videoDownloadsEnabled", default: false)
}
