//
//  AgentText.swift
//  Notchyard
//
//  Text helpers for agent replies: the fenced code blocks of a Markdown message, and
//  whether macOS reports the screen as shared (for privacy mode).
//

import CoreGraphics
import Foundation

enum AgentText {
    /// The contents of every fenced code block (``` or ~~~) in `markdown`, in order,
    /// without the fences. An unclosed block runs to the end of the message.
    static func codeBlocks(in markdown: String) -> [String] {
        var blocks: [String] = []
        var current: [Substring]?
        var fence: Substring = ""
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " })
            if let open = current {
                let run = trimmed.prefix(while: { $0 == fence.first })
                if run.count >= fence.count, trimmed.dropFirst(run.count).allSatisfy({ $0 == " " || $0 == "\r" }) {
                    blocks.append(open.joined(separator: "\n"))
                    current = nil
                } else {
                    current = open + [line.hasSuffix("\r") ? line.dropLast() : line]
                }
            } else if let marker = fenceMarker(trimmed) {
                fence = marker
                current = []
            }
        }
        if let open = current, !open.isEmpty { blocks.append(open.joined(separator: "\n")) }
        return blocks
    }

    private static func fenceMarker(_ line: Substring) -> Substring? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let marker = line.prefix(while: { $0 == first })
        guard marker.count >= 3 else { return nil }
        // A backtick fence's info string cannot contain backticks.
        if first == "`", line.dropFirst(marker.count).contains("`") { return nil }
        return marker
    }

    /// The code of `markdown` for copying: its blocks separated by a blank line, or nil when
    /// it has none.
    static func copyableCode(in markdown: String) -> String? {
        let blocks = codeBlocks(in: markdown)
        return blocks.isEmpty ? nil : blocks.joined(separator: "\n\n")
    }

    /// `CGSessionCopyCurrentDictionary` (public) carries this flag while macOS Screen Sharing
    /// or Remote Management is viewing or controlling the session.
    static func isScreenShared(sessionInfo: [String: Any]?) -> Bool {
        (sessionInfo?["CGSSessionScreenIsShared"] as? NSNumber)?.boolValue ?? false
    }

    static func currentScreenShared() -> Bool {
        isScreenShared(sessionInfo: CGSessionCopyCurrentDictionary() as? [String: Any])
    }
}
