//
//  DockFavicon.swift
//  boringNotch
//
//  Favicon lookup and loading for the Dock tab (PR 1109), with URLSession and an in-memory
//  cache instead of an image-loading package. Requests only go to the sites the user added.
//

import AppKit
import SwiftUI

enum DockFavicon {
    /// Finds an icon for a website: the page's `<link rel="…icon…">`, else its `og:image`,
    /// else `/favicon.ico` on the same host.
    static func resolveIconURL(for pageURL: URL) async -> URL? {
        guard isWebURL(pageURL) else { return nil }
        let fallback = URL(string: "/favicon.ico", relativeTo: pageURL)?.absoluteURL

        guard let (data, _) = try? await URLSession.shared.data(from: pageURL),
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        else { return fallback }

        let tags = matches(of: #"<(?:link|meta)\b[^>]*>"#, in: html)
        let icon = tags.first { tag in
            tag.lowercased().hasPrefix("<link")
                && attribute("rel", in: tag).map { $0.lowercased().contains("icon") } == true
        }.flatMap { attribute("href", in: $0) }
        let ogImage = tags.first { attribute("property", in: $0)?.lowercased() == "og:image" }
            .flatMap { attribute("content", in: $0) }

        for candidate in [icon, ogImage].compactMap({ $0 }) {
            let decoded = candidate.replacingOccurrences(of: "&amp;", with: "&")
            if let url = URL(string: decoded, relativeTo: pageURL)?.absoluteURL, isWebURL(url) {
                return url
            }
        }
        return fallback
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "https" || scheme == "http") && url.host?.isEmpty == false
    }

    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = #"\b"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag))
        else { return nil }
        for group in 1...2 {
            if let range = Range(match.range(at: group), in: tag) {
                return String(tag[range])
            }
        }
        return nil
    }
}

/// Loaded icons, shared by the Dock tab and its settings. Concurrent requests for one URL share
/// a single download.
@MainActor
final class DockFaviconCache {
    static let shared = DockFaviconCache()

    private let cache = NSCache<NSURL, NSImage>()
    private var inFlight: [URL: Task<NSImage?, Never>] = [:]

    func cachedImage(for url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> NSImage? {
        if let image = cachedImage(for: url) { return image }
        guard DockFavicon.isWebURL(url) else { return nil }
        if let task = inFlight[url] { return await task.value }

        let task = Task<NSImage?, Never> {
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            return NSImage(data: data)
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}

struct DockFaviconImage: View {
    let url: URL?
    let size: CGFloat
    var cornerRadius: CGFloat = 3

    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else if url == nil || failed {
                Image(systemName: "app.dashed")
                    .resizable()
                    .scaledToFit()
                    .opacity(0.5)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .task(id: url) {
            failed = false
            guard let url else {
                image = nil
                return
            }
            image = DockFaviconCache.shared.cachedImage(for: url)
            guard image == nil else { return }
            image = await DockFaviconCache.shared.image(for: url)
            failed = image == nil
        }
    }
}
